"""User-installed Gemini Web bridge. Credentials never leave this host except to Google."""
import asyncio
import concurrent.futures
import fcntl
import hmac
import http.server
import inspect
import json
import re
import os
from pathlib import Path
import secrets
import hashlib
import subprocess
import sys
import threading
import time
from contextlib import asynccontextmanager
import urllib.request
import urllib.parse
import uuid

os.umask(0o077)
ROOT = Path(__file__).resolve().parent
STATE = ROOT / 'private'
SESSION = STATE / 'session.json'
REQUESTS_ROOT = STATE / 'requests'
PORT = 4984
BASE = f'http://127.0.0.1:{PORT}'

_TERMINAL_STAGES = {'failed', 'response_received', 'cancelled'}
_LONG_TASK_HEADER = 'X-StoryMentor-Task'
_LONG_TASK_VALUE = 'analyzeImportedScript'
_SHORT_GENERATION_TIMEOUT = 540
_SHORT_HANDLER_TIMEOUT = 590
_LONG_GENERATION_TIMEOUT = 1800
_LONG_HANDLER_TIMEOUT = 1920


def _utc_now():
    return time.strftime('%Y-%m-%dT%H:%M:%S', time.gmtime()) + f'.{time.time_ns() % 1_000_000_000:09d}Z'


def _atomic_write(path, data, mode=0o600):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    temporary = path.with_name(f'.{path.name}.{uuid.uuid4().hex}.tmp')
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
    descriptor = os.open(temporary, flags, mode)
    try:
        with os.fdopen(descriptor, 'wb') as handle:
            descriptor = None
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
        os.chmod(path, mode)
    finally:
        if descriptor is not None:
            os.close(descriptor)
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass


class RequestJournal:
    """Small local, atomic audit trail for one authenticated chat request."""

    def __init__(self, body):
        self.request_id = uuid.uuid4().hex
        REQUESTS_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(REQUESTS_ROOT, 0o700)
        self.directory = REQUESTS_ROOT / self.request_id
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=False)
        os.chmod(self.directory, 0o700)
        self._lock = threading.Lock()
        self._metadata = {
            'request_id': self.request_id,
            'body_bytes': len(body),
            'body_sha256': hashlib.sha256(body).hexdigest(),
            'attempts': 0,
            'response_bytes': 0,
            'attempt1': {'number': 1, 'kind': 'client_dispatch', 'google_ack': False},
            'unsupported_generation_parameters': ['max_tokens', 'temperature'],
            'current_stage': None,
            'stages': {},
        }
        _atomic_write(self.directory / 'request.json', body)
        self.stage('received')

    def _write_metadata(self):
        encoded = json.dumps(
            self._metadata, ensure_ascii=False, sort_keys=True, indent=2
        ).encode('utf-8')
        _atomic_write(self.directory / 'metadata.json', encoded)

    def stage(self, name, **fields):
        with self._lock:
            current = self._metadata.get('current_stage')
            if current in _TERMINAL_STAGES:
                return
            entry = {'at': _utc_now(), **fields}
            self._metadata['current_stage'] = name
            self._metadata['stages'][name] = entry
            if name == 'provider_dispatch':
                self._metadata['attempts'] = 1
                self._metadata['attempt1']['dispatches'] = 1
                self._metadata['attempt1']['dispatch_at'] = entry['at']
            self._write_metadata()

    def budget(self, long_task, generation_timeout=None, handler_timeout=None):
        with self._lock:
            self._metadata['timeout_profile'] = 'long_import_analysis' if long_task else 'standard'
            self._metadata['generation_timeout_seconds'] = generation_timeout if generation_timeout is not None else (_LONG_GENERATION_TIMEOUT if long_task else _SHORT_GENERATION_TIMEOUT)
            self._metadata['handler_timeout_seconds'] = handler_timeout if handler_timeout is not None else (_LONG_HANDLER_TIMEOUT if long_task else _SHORT_HANDLER_TIMEOUT)
            self._write_metadata()

    def add_response_bytes(self, count):
        with self._lock:
            self._metadata['response_bytes'] = self._metadata.get('response_bytes', 0) + int(count)
            self._write_metadata()

    def prompt(self, value):
        encoded = value.encode('utf-8')
        with self._lock:
            _atomic_write(self.directory / 'prompt.txt', encoded)
            self._metadata['prompt_chars'] = len(value)
            self._metadata['prompt_bytes'] = len(encoded)
            self._metadata['prompt_sha256'] = hashlib.sha256(encoded).hexdigest()
            self._write_metadata()

    def output_metadata(self, metadata):
        with self._lock:
            if len(metadata) > 0 and isinstance(metadata[0], str) and metadata[0]:
                self._metadata['cid'] = metadata[0]
            if len(metadata) > 1 and isinstance(metadata[1], str) and metadata[1]:
                self._metadata['rid'] = metadata[1]
            self._write_metadata()

    def partial_response(self, value):
        encoded = value.encode('utf-8')
        with self._lock:
            _atomic_write(self.directory / 'partial-response.txt', encoded)
            self._metadata['answer_chars'] = len(value)
            self._metadata['last_answer_at'] = _utc_now()
            self._write_metadata()

    def provider_prompt(self, value):
        encoded = value.encode('utf-8')
        with self._lock:
            _atomic_write(self.directory / 'provider-prompt.txt', encoded)
            self._metadata['provider_prompt_bytes'] = len(encoded)
            self._metadata['provider_prompt_sha256'] = hashlib.sha256(encoded).hexdigest()
            self._write_metadata()

    def attachment(self, path, data, chars):
        with self._lock:
            _atomic_write(path, data)
            self._metadata['attachment'] = {
                'filename': path.name,
                'bytes': len(data),
                'chars': int(chars),
                'sha256': hashlib.sha256(data).hexdigest(),
            }
            self._write_metadata()


async def _close_client(client, timeout=5):
    if client is None:
        return
    task = asyncio.create_task(client.close())
    try:
        done, _ = await asyncio.wait({task}, timeout=timeout)
    except BaseException:
        done = set()
    if done:
        try:
            task.result()
        except BaseException:
            pass
    else:
        task.cancel()
        task.add_done_callback(_consume_task)


async def _cancel_task(task, timeout=5):
    if task.done():
        _consume_task(task)
        return
    task.cancel()
    try:
        done, _ = await asyncio.wait({task}, timeout=timeout)
    except BaseException:
        done = set()
    if done:
        _consume_task(task)
    else:
        task.add_done_callback(_consume_task)


def _consume_task(task):
    try:
        task.result()
    except BaseException:
        pass


async def _run_with_deadline(operation, timeout):
    task = asyncio.create_task(operation)
    try:
        done, _ = await asyncio.wait({task}, timeout=timeout)
    except asyncio.CancelledError:
        await _cancel_task(task)
        raise
    if done:
        return task.result()
    await _cancel_task(task)
    raise TimeoutError('Gemini operation deadline exceeded.')


async def _generate_with_deadline(client, prompt, model, timeout=_SHORT_GENERATION_TIMEOUT, journal=None, files=None):
    """Bound cancellation separately so handler cleanup cannot consume its budget."""
    return await _run_with_deadline(
        generate_once(client, prompt, model=model, trace=_GenerationTrace(journal), files=files or None, timeout=timeout), timeout
    )



_WHOLE_SOURCE_OPEN = '<完整原稿>'
_WHOLE_SOURCE_CLOSE = '</完整原稿>'
_WHOLE_SOURCE_ATTACHMENT_THRESHOLD = 50_000


def prepare_generation_prompt(prompt, journal=None):
    """Move one large, explicitly delimited manuscript to one vendor attachment.

    Ambiguous marker structure remains inline so this optimization never guesses at
    user content. The attachment is UTF-8 Markdown and is written atomically.
    """
    opens = prompt.count(_WHOLE_SOURCE_OPEN)
    closes = prompt.count(_WHOLE_SOURCE_CLOSE)
    if opens != 1 or closes != 1:
        return prompt, []
    start = prompt.find(_WHOLE_SOURCE_OPEN)
    end = prompt.find(_WHOLE_SOURCE_CLOSE, start + len(_WHOLE_SOURCE_OPEN))
    if start < 0 or end < 0 or end <= start:
        return prompt, []
    source_start = start + len(_WHOLE_SOURCE_OPEN)
    source = prompt[source_start:end]
    if len(source) < _WHOLE_SOURCE_ATTACHMENT_THRESHOLD:
        return prompt, []
    data = source.encode('utf-8')
    if journal is None:
        return prompt, []
    path = journal.directory / 'source.txt'
    journal.attachment(path, data, len(source))
    inline = (
        _WHOLE_SOURCE_OPEN
        + '\n[完整原稿在唯一 source.txt 附件中；整本统一阅读分析，不进行多轮或分块发送。]\n'
        + _WHOLE_SOURCE_CLOSE
    )
    provider_prompt = prompt[:start] + inline + prompt[end + len(_WHOLE_SOURCE_CLOSE):]
    journal.provider_prompt(provider_prompt)
    return provider_prompt, [path]



class _NullContext:
    def __enter__(self):
        return self
    def __exit__(self, exc_type, exc, tb):
        return False


class _VendorTimeoutScope:
    """Temporarily set client watchdog and transport timeouts independently."""

    def __init__(self, client, seconds, live_seconds=None):
        self.client = client
        self.seconds = seconds
        self.live_seconds = live_seconds if live_seconds is not None else seconds
        self._saved = []

    def __enter__(self):
        targets = [(self.client, self.seconds)]
        try:
            targets.append((self.client._live_client, self.live_seconds))
        except Exception:
            pass
        seen = set()
        for target, seconds in targets:
            if id(target) in seen:
                continue
            seen.add(id(target))
            for name in ('timeout', 'watchdog_timeout'):
                if not hasattr(target, name):
                    continue
                self._saved.append((target, name, getattr(target, name)))
                setattr(target, name, seconds)
        return self

    def __exit__(self, exc_type, exc, tb):
        for target, name, value in reversed(self._saved):
            setattr(target, name, value)
        self._saved.clear()
        return False


def timeout_profile(task_header):
    """Return long budgets only for the exact, app-owned task marker."""
    if task_header == _LONG_TASK_VALUE:
        return _LONG_GENERATION_TIMEOUT, _LONG_HANDLER_TIMEOUT, True
    return _SHORT_GENERATION_TIMEOUT, _SHORT_HANDLER_TIMEOUT, False


def build_prompt(messages, response_format=None):
    """Build the one prompt sent to Gemini from the OpenAI-compatible body."""
    prompt = '\n\n'.join(
        m.get('role', 'user').upper() + ': ' + m['content'] for m in messages
    )
    if (response_format or {}).get('type') == 'json_object':
        prompt += '\n\n请只输出完整合法的 JSON，不要添加 Markdown 代码围栏。'
    return prompt


def session():
    STATE.mkdir(mode=0o700, exist_ok=True)
    data = json.loads(SESSION.read_text())
    if not data.get('psid') or not data.get('psidts'):
        raise ValueError('missing session')
    return data



class _TracedResponse:
    """Response facade that records status and bytes, without retaining payloads."""

    def __init__(self, response, trace):
        self._response = response
        self._trace = trace

    def __getattr__(self, name):
        return getattr(self._response, name)

    async def aiter_content(self, *args, **kwargs):
        try:
            async for chunk in self._response.aiter_content(*args, **kwargs):
                if chunk:
                    self._trace.first_byte(len(chunk))
                yield chunk
        except BaseException:
            # EOF means natural iterator completion only; errors/cancellation
            # must remain distinguishable from a completed HTTP body.
            raise
        else:
            self._trace.response_eof()


class _GenerationTrace:
    """Safe local transport milestones; never records URLs, headers or body."""

    def __init__(self, journal=None):
        self.journal = journal
        self._first_byte_recorded = False

    def stage(self, name, **fields):
        if self.journal:
            self.journal.stage(name, **fields)

    def output_metadata(self, output):
        if self.journal:
            metadata = getattr(output, 'metadata', None)
            if isinstance(metadata, list) and metadata:
                self.journal.output_metadata(metadata)

    def partial_response(self, value):
        if self.journal:
            self.journal.partial_response(value)

    def response_eof(self):
        if self.journal:
            self.journal.stage('response_eof')

    def first_byte(self, size):
        if self.journal:
            if not self._first_byte_recorded:
                self.journal.stage('response_first_byte', bytes=int(size))
                self._first_byte_recorded = True
            self.journal.add_response_bytes(size)

    def install(self, client):
        """Wrap the pinned curl session's stream method for this request only."""
        try:
            session = client._live_client
            original = session.stream
        except (AttributeError, RuntimeError):
            # Test doubles and future clients without curl transport still get
            # generation/partial-response journaling; transport milestones are
            # simply unavailable. The pinned production client has this surface.
            return None
        trace = self

        @asynccontextmanager
        async def traced_stream(*args, **kwargs):
            trace.stage('generate_post_started')
            async with original(*args, **kwargs) as response:
                trace.stage('http_status', status=int(response.status_code))
                yield _TracedResponse(response, trace)

        # AsyncSession.stream is looked up on the instance by vendor _generate.
        # A plain closure is intentionally used: instance attributes are not bound.
        session.stream = traced_stream
        return session, original

    @staticmethod
    def restore(installed):
        if installed:
            session, original = installed
            session.stream = original


async def generate_once(client, prompt, trace=None, **kwargs):
    """Call the pinned client while disabling its automatic generation retries.

    gemini-webapi 2.1.1 exposes ``current_retry`` only on the decorated private
    ``_generate`` wrapper. The public method forwards unknown keyword arguments
    to that wrapper, where ``current_retry=0`` is consumed before the HTTP request.
    Verify that contract so a package change cannot silently resend a whole prompt.
    """
    try:
        parameters = inspect.signature(
            client._generate, follow_wrapped=False
        ).parameters
    except (AttributeError, TypeError, ValueError) as exc:
        raise RuntimeError(
            'Gemini one-shot safety check failed: cannot inspect _generate.'
        ) from exc

    if 'current_retry' not in parameters:
        raise RuntimeError(
            'Gemini one-shot safety check failed: pinned _generate wrapper '
            'does not expose current_retry.'
        )

    request_kwargs = dict(kwargs)
    request_kwargs['current_retry'] = 0
    installed = None
    if trace is not None:
        installed = trace.install(client)
        trace.stage('generation_started')
    stream = None
    try:
        stream = client.generate_content_stream(prompt, **request_kwargs)
        last_output = None
        last_text = None
        async for output in stream:
            last_output = output
            if trace is not None:
                trace.output_metadata(output)
            text_value = getattr(output, 'text', None)
            if isinstance(text_value, str) and text_value != last_text:
                last_text = text_value
                if trace is not None:
                    trace.partial_response(text_value)
        if last_output is None:
            raise RuntimeError('Gemini stream produced no output.')
        return last_output
    finally:
        if stream is not None:
            close_stream = getattr(stream, 'aclose', None)
            if close_stream is not None:
                try:
                    await close_stream()
                except BaseException:
                    pass
        if trace is not None:
            trace.restore(installed)


def authenticated_health(key, parent=None, require_version=True):
    try:
        headers={'Authorization':'Bearer '+key}
        if parent is not None: headers['X-StoryMentor-App-PID'] = str(parent)
        req=urllib.request.Request(BASE+'/health',headers=headers)
        with urllib.request.urlopen(req,timeout=1) as response:
            data = json.load(response)
            return (data.get('service')=='storymentor-gemini-web'
                    and (not require_version or data.get('adapter_version') == 'jobs-v1'))
    except Exception:
        return False


def start(parent):
    with (STATE/'startup.lock').open('w') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        s=session()
        if not authenticated_health(s['local_api_key'], parent=parent, require_version=True):
            # An older runtime may still own the port. Wait for its installer/app
            # shutdown; never kill it because it could own an active job.
            if authenticated_health(s['local_api_key'], require_version=False):
                deadline = time.monotonic() + 15
                while time.monotonic() < deadline and authenticated_health(s['local_api_key'], require_version=False):
                    time.sleep(.2)
                if authenticated_health(s['local_api_key'], require_version=False):
                    raise RuntimeError('旧版 Gemini runtime 仍在运行，未强制终止。')
            subprocess.Popen([sys.executable,str(Path(__file__).resolve()),'serve',str(parent)],
                stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                start_new_session=True)
            for _ in range(60):
                if authenticated_health(s['local_api_key'], parent=parent, require_version=True): break
                time.sleep(.2)
            else: raise RuntimeError('bridge failed to start')
        print(json.dumps({'apiKey':s['local_api_key'],'baseURL':BASE+'/v1'}))



_UUID_RE = re.compile(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-5][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$')
_JOB_GENERATION_TIMEOUT = 7200
_JOB_IDLE_SECONDS = 15
_VENDOR_RECOVERY_TIMEOUT = 300
_RECOVERY_POLL_INTERVAL = 15
_RECOVERY_MAX_SECONDS = 600
_RECOVERY_READ_TIMEOUT = 30


def _canonical_request(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode('utf-8')


def _normalize_job_id(value):
    if not isinstance(value, str) or not _UUID_RE.fullmatch(value):
        return None
    try:
        return str(uuid.UUID(value)).lower()
    except (ValueError, AttributeError):
        return None


def _valid_job_id(value):
    return _normalize_job_id(value) is not None


class _JobJournal:
    """Durable job journal implementing the generation trace surface."""
    def __init__(self, directory, body):
        self.request_id = _normalize_job_id(directory.name) or directory.name.lower()
        self.directory = directory.with_name(self.request_id)
        self._lock = threading.Lock()
        self._metadata = {
            'job_id': self.request_id, 'status': 'queued', 'phase': 'queued',
            'request_sha256': hashlib.sha256(body).hexdigest(),
            'response_bytes': 0, 'answer_chars': 0, 'stages': {},
        }
        directory = self.directory
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(directory, 0o700)
        _atomic_write(directory / 'request.json', body)
        self._write()

    @classmethod
    def load(cls, directory):
        obj = cls.__new__(cls)
        source_directory = directory
        normalized = _normalize_job_id(directory.name) or directory.name.lower()
        obj.request_id = normalized; obj.directory = directory.with_name(normalized); obj._lock = threading.Lock()
        obj._metadata = json.loads((source_directory / 'metadata.json').read_text())
        obj._metadata['job_id'] = normalized
        return obj

    def _write(self):
        _atomic_write(self.directory / 'metadata.json', json.dumps(self._metadata, ensure_ascii=False, sort_keys=True, indent=2).encode())

    def stage(self, name, **fields):
        with self._lock:
            # Completed and explicitly cancelled jobs are immutable. Failed and
            # interrupted jobs remain recoverable through the same CID/RID; a
            # recovery poll must therefore be able to move them back to running.
            if self._metadata.get('status') in {'completed', 'cancelled'}:
                return
            self._metadata['phase'] = name
            self._metadata['current_stage'] = name
            self._metadata.setdefault('stages', {})[name] = {'at': _utc_now(), **fields}
            if name == 'response_received': self._metadata['status'] = 'completed'
            elif name == 'cancelled': self._metadata['status'] = 'cancelled'
            elif name == 'interrupted': self._metadata['status'] = 'interrupted'
            elif name == 'failed': self._metadata['status'] = 'failed'
            elif name in {'queued', 'running'}: self._metadata['status'] = name
            elif name == 'recovery_poll': self._metadata['status'] = 'running'
            self._write()

    def budget(self, long_task, generation_timeout=None, handler_timeout=None):
        with self._lock:
            self._metadata['timeout_profile'] = 'job_2h' if generation_timeout == _JOB_GENERATION_TIMEOUT else 'long_import_analysis'
            self._metadata['generation_timeout_seconds'] = generation_timeout or _LONG_GENERATION_TIMEOUT
            self._metadata['handler_timeout_seconds'] = handler_timeout or _LONG_HANDLER_TIMEOUT
            self._write()

    def add_response_bytes(self, count):
        with self._lock:
            self._metadata['response_bytes'] = self._metadata.get('response_bytes', 0) + int(count); self._write()

    def prompt(self, value):
        data = value.encode(); _atomic_write(self.directory / 'prompt.txt', data)
        with self._lock:
            self._metadata['prompt_chars'] = len(value); self._metadata['prompt_bytes'] = len(data); self._metadata['prompt_sha256'] = hashlib.sha256(data).hexdigest(); self._write()

    def provider_prompt(self, value):
        data = value.encode(); _atomic_write(self.directory / 'provider-prompt.txt', data)
        with self._lock:
            self._metadata['provider_prompt_bytes'] = len(data); self._metadata['provider_prompt_sha256'] = hashlib.sha256(data).hexdigest(); self._write()

    def attachment(self, path, data, chars):
        _atomic_write(path, data)
        with self._lock:
            self._metadata['attachment'] = {'filename': path.name, 'bytes': len(data), 'chars': chars, 'sha256': hashlib.sha256(data).hexdigest()}; self._write()

    def partial_response(self, value):
        data = value.encode(); _atomic_write(self.directory / 'partial-response.txt', data)
        with self._lock:
            self._metadata['answer_chars'] = len(value); self._metadata['last_answer_at'] = _utc_now(); self._write()

    def output_metadata(self, metadata):
        with self._lock:
            if metadata and isinstance(metadata[0], str): self._metadata['cid'] = metadata[0]
            if len(metadata) > 1 and isinstance(metadata[1], str): self._metadata['rid'] = metadata[1]
            self._write()

    def snapshot(self):
        with self._lock: return dict(self._metadata)


def select_recovery_model_turn(history, cid, rid=None):
    if not isinstance(cid, str) or not isinstance(rid, str) or not rid:
        return None
    for turn in getattr(history, 'turns', []) or []:
        if getattr(turn, 'role', '') != 'model': continue
        output = getattr(turn, 'model_output', None)
        metadata = getattr(output, 'metadata', None) if output else None
        if not isinstance(metadata, list) or not metadata or metadata[0] != cid: continue
        if rid and (len(metadata) < 2 or metadata[1] != rid): continue
        return output
    return None


def is_complete_cards_json(value):
    """Return true only for the complete import payload accepted by Swift."""
    if not isinstance(value, str):
        return False
    candidate = value.strip()
    if candidate.startswith('```') and candidate.endswith('```'):
        candidate = re.sub(r'^```(?:json)?\s*', '', candidate, flags=re.IGNORECASE)
        candidate = re.sub(r'\s*```$', '', candidate)
    try:
        payload = json.loads(candidate)
    except (TypeError, ValueError, json.JSONDecodeError):
        return False
    return (
        isinstance(payload, dict)
        and isinstance(payload.get('cards'), list)
        and bool(payload['cards'])
        and all(isinstance(card, dict) for card in payload['cards'])
    )


def recovery_text_extends_partial(candidate_text, partial_text):
    """Only a strictly longer history snapshot can prove progress/completion."""
    return (
        isinstance(candidate_text, str)
        and isinstance(partial_text, str)
        and bool(candidate_text)
        and len(candidate_text) > len(partial_text)
    )


def find_request_records(requests_root, body_sha256):
    if not re.fullmatch(r"[0-9a-fA-F]{64}", body_sha256 or ""):
        return []
    matches = []
    if not requests_root.is_dir(): return matches
    for directory in requests_root.iterdir():
        if not directory.is_dir(): continue
        request_path = directory / "request.json"
        metadata_path = directory / "metadata.json"
        try:
            raw = request_path.read_bytes()
            if hashlib.sha256(raw).hexdigest().lower() != body_sha256.lower(): continue
            metadata = json.loads(metadata_path.read_text())
            partial_path = directory / "partial-response.txt"
            text = partial_path.read_text() if partial_path.exists() else ""
            matches.append({
                "request_id": directory.name,
                "body_sha256": hashlib.sha256(raw).hexdigest(),
                "status": metadata.get("status") or metadata.get("current_stage") or "unknown",
                "text": text,
                "_mtime": request_path.stat().st_mtime,
            })
        except (OSError, ValueError, json.JSONDecodeError):
            continue
    matches.sort(key=lambda item: item.pop("_mtime"), reverse=True)
    return matches


def serve(parent, *, port=PORT, session_data=None, vendor_factory=None, parent_probe=None, jobs_root_override=None):
    s=session_data or session()
    os.environ['GEMINI_COOKIE_PATH']=str(STATE/'cache')
    if vendor_factory is None:
        from gemini_webapi import GeminiClient
    else:
        GeminiClient = vendor_factory
    if vendor_factory is None:
        from gemini_webapi.utils.logger import logger
        logger.remove()
    loop=asyncio.new_event_loop()
    threading.Thread(target=loop.run_forever,daemon=True).start()
    client=None
    gate=asyncio.Lock()
    jobs = {}
    job_tasks = {}
    recovery_tasks = {}
    jobs_root = Path(jobs_root_override) if jobs_root_override is not None else STATE / 'jobs'
    jobs_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    parent_holder = {'pid': parent}

    async def perform(path, body, journal=None, long_task=False, generation_timeout=None):
        nonlocal client
        async with gate:
            try:
                if journal:
                    journal.budget(long_task, generation_timeout=generation_timeout)
                if client is None:
                    if journal:
                        journal.stage('client_initializing')
                    candidate=GeminiClient(s['psid'],s['psidts'])
                    try:
                        # The vendor timeout is the whole stream timeout. Keep it aligned
                        # with the outer generation deadline; only initialization gets the
                        # shorter safety cap.
                        await _run_with_deadline(
                            candidate.init(
                                timeout=_SHORT_GENERATION_TIMEOUT,
                                watchdog_timeout=_SHORT_GENERATION_TIMEOUT,
                                auto_refresh=True,
                                verbose=False,
                            ),
                            90,
                        )
                    except BaseException:
                        await _close_client(candidate)
                        raise
                    client=candidate
                models={m.model_name:m for m in client.list_models() or [] if m.is_available and m.model_name}
                if path=='/v1/models':
                    return {'object':'list','data':[{'id':name,'object':'model','owned_by':'google'} for name in models]}
                name=body.get('model') or 'gemini-argon'
                if name not in models:
                    if journal:
                        journal.stage('failed', error_type='ModelUnavailable')
                    return {'error':{'message':'所选模型不在当前网页账号的可用列表中。'}},400
                if body.get('stream'):
                    if journal:
                        journal.stage('failed', error_type='StreamingUnsupported')
                    return {'error':{'message':'网页连接暂不支持流式输出。'}},400
                messages=body.get('messages',[])
                if not messages or any(not isinstance(m.get('content'),str) for m in messages):
                    if journal:
                        journal.stage('failed', error_type='InvalidMessages')
                    return {'error':{'message':'需要文本 messages。'}},400
                prompt = build_prompt(messages, body.get('response_format'))
                if journal:
                    journal.stage('model_ready')
                    journal.prompt(prompt)
                    prompt, files = prepare_generation_prompt(prompt, journal)
                    if not files:
                        journal.provider_prompt(prompt)
                    journal.stage('provider_dispatch')
                else:
                    files = []
                chosen_generation_timeout = generation_timeout or (_LONG_GENERATION_TIMEOUT if long_task else _SHORT_GENERATION_TIMEOUT)
                # gemini_webapi performs its own history recovery after an HTTP
                # EOF and uses the client's timeout for that polling loop. Keep
                # that internal loop short; durable jobs recover through our
                # CID/RID journal instead of occupying the outer deadline for
                # hours after the socket has already ended.
                vendor_timeout = min(chosen_generation_timeout, _VENDOR_RECOVERY_TIMEOUT)
                timeout_scope = (
                    _VendorTimeoutScope(
                        client, vendor_timeout, live_seconds=chosen_generation_timeout
                    )
                    if long_task else None
                )
                with timeout_scope or _NullContext():
                    result=await _generate_with_deadline(
                        client, prompt, models[name],
                        timeout=chosen_generation_timeout,
                        journal=journal, files=files,
                    )
                if journal:
                    journal.stage('response_received')
                return {'id':'chatcmpl-'+uuid.uuid4().hex,'object':'chat.completion','created':int(time.time()),
                    'model':name,'choices':[{'index':0,'message':{'role':'assistant','content':result.text},'finish_reason':'stop'}]}
            except asyncio.CancelledError:
                if journal:
                    journal.stage('cancelled', reason='task_cancelled')
                active_client = client
                client = None
                await _close_client(active_client)
                raise
            except TimeoutError:
                if journal:
                    journal.stage('failed', error_type='TimeoutError')
                active_client = client
                client=None
                await _close_client(active_client)
                return {'error':{'message':'Gemini 网页会话请求超时。'}},504
            except Exception as exc:
                if journal:
                    if hasattr(journal, '_metadata'):
                        journal._metadata['error'] = type(exc).__name__
                    journal.stage('failed', error_type=type(exc).__name__)
                active_client = client
                client=None
                await _close_client(active_client)
                # Exception strings can contain session material. Never return or log them.
                return {'error':{'message':'Gemini 网页会话请求失败，请检查网络、网页额度或更新登录会话。'}},502


    def job_payload(record):
        metadata = record.snapshot()
        text = ''
        path = record.directory / 'partial-response.txt'
        if path.exists():
            try: text = path.read_text()
            except Exception: text = ''
        return {
            'job_id': record.request_id,
            'status': metadata.get('status', 'queued'),
            'phase': metadata.get('phase', 'queued'),
            'text': text,
            'answer_chars': metadata.get('answer_chars', len(text)),
            'last_answer_at': metadata.get('last_answer_at'),
            **({'error': metadata['error']} if metadata.get('error') else {}),
            **({'error_type': metadata.get('stages', {}).get('failed', {}).get('error_type')} if metadata.get('stages', {}).get('failed', {}).get('error_type') else {}),
        }

    def load_job(job_id):
        job_id = _normalize_job_id(job_id)
        if job_id is None: return None
        directory = jobs_root / job_id
        if not directory.is_dir() or not (directory / 'metadata.json').exists(): return None
        return _JobJournal.load(directory)

    async def run_job(job_id):
        record = jobs[job_id]
        record.stage('running')
        try:
            envelope = json.loads((record.directory / 'request.json').read_text())
            request = envelope.get('request', envelope)
            result = await perform('/v1/chat/completions', request, record, True, _JOB_GENERATION_TIMEOUT)
            if isinstance(result, tuple):
                record._metadata.setdefault('error', result[0].get('error', {}).get('message', 'Gemini request failed'))
                if not record.snapshot().get('stages', {}).get('failed'):
                    record.stage('failed', error_type='ProviderRequestFailed')
            elif record.snapshot().get('status') not in {'cancelled', 'interrupted'}:
                record.stage('response_received')
        except asyncio.CancelledError:
            record.stage('cancelled', reason='job_cancelled')
        except Exception as exc:
            record._metadata['error'] = type(exc).__name__
            record.stage('failed', error_type=type(exc).__name__)
        finally:
            job_tasks.pop(job_id, None)

    async def submit_job(job_id, request, raw):
        job_id = _normalize_job_id(job_id)
        if job_id is None: return {'error': {'message': 'job_id 格式无效。'}}, 400
        # Canonicalize at the service boundary too, so direct callers cannot
        # create different request hashes for UUID case variants.
        raw = _canonical_request({'job_id': job_id, 'request': request})
        directory = jobs_root / job_id
        digest = hashlib.sha256(raw).hexdigest()
        existing = jobs.get(job_id) or load_job(job_id)
        if existing:
            jobs[job_id] = existing
            metadata = existing.snapshot()
            if metadata.get('request_sha256') != digest:
                return {'error': {'message': 'job_id 已存在但请求内容不同。'}}, 409
            if metadata.get('status') == 'queued' and job_id not in job_tasks and job_id not in recovery_tasks:
                job_tasks[job_id] = asyncio.create_task(run_job(job_id))
            return job_payload(existing), 200
        record = _JobJournal(directory, raw)
        record._metadata['request_sha256'] = digest
        record._write()
        jobs[job_id] = record
        job_tasks[job_id] = asyncio.create_task(run_job(job_id))
        return job_payload(record), 202

    async def cancel_job(job_id):
        job_id = _normalize_job_id(job_id)
        record = jobs.get(job_id) or load_job(job_id)
        if not record: return {'error': {'message': 'job 不存在。'}}, 404
        jobs[job_id] = record
        status = record.snapshot().get('status')
        if status in {'completed', 'failed', 'cancelled', 'interrupted'}:
            return job_payload(record), 200
        task = job_tasks.get(job_id)
        recovery_task = recovery_tasks.get(job_id)
        if task:
            task.cancel()
        if recovery_task:
            recovery_task.cancel()
        record.stage('cancelled', reason='cancel_requested')
        return job_payload(record), 202

    async def run_recovery(job_id, record, cid):
        """Poll the existing Gemini turn without ever submitting a new prompt."""
        started = time.monotonic()
        attempt = 0
        try:
            while time.monotonic() - started < _RECOVERY_MAX_SECONDS:
                attempt += 1
                try:
                    remaining = _RECOVERY_MAX_SECONDS - (time.monotonic() - started)
                    async def read_history():
                        if client is None:
                            await perform('/v1/models', {}, None)
                        async with gate:
                            return await client.read_chat(cid)
                    history = await _run_with_deadline(
                        read_history(), min(_RECOVERY_READ_TIMEOUT, max(1, remaining))
                    )
                except asyncio.CancelledError:
                    raise
                except Exception:
                    history = None

                metadata = record.snapshot()
                output = select_recovery_model_turn(
                    history, cid, metadata.get('rid')
                ) if history else None
                text = getattr(output, 'text', '') if output else ''
                partial_path = record.directory / 'partial-response.txt'
                existing_text = partial_path.read_text() if partial_path.exists() else ''
                if is_complete_cards_json(text):
                    record.partial_response(text)
                    record.output_metadata(getattr(output, 'metadata', [cid]))
                    record.stage('response_received')
                    return
                # A longer but malformed history snapshot is progress only; it
                # cannot prove completion and must never be promoted to completed.
                if recovery_text_extends_partial(text, existing_text):
                    record.partial_response(text)
                record.stage(
                    'recovery_poll', cid=cid, attempt=attempt,
                    answer_chars=len(existing_text),
                )
                await asyncio.sleep(_RECOVERY_POLL_INTERVAL)
            record._metadata['error'] = '恢复轮询超时，未找到同一 CID/RID 的完整 cards JSON；已保留部分结果，未重新提交原稿。'
            record.stage('failed', error_type='RecoveryTimeout')
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            record._metadata['error'] = '恢复任务异常结束，已保留部分结果，未重新提交原稿。'
            record.stage('failed', error_type=type(exc).__name__)
        finally:
            recovery_tasks.pop(job_id, None)

    async def recover_job(job_id):
        job_id = _normalize_job_id(job_id)
        record = jobs.get(job_id) or load_job(job_id)
        if not record: return {'error': {'message': 'job 不存在。'}}, 404
        jobs[job_id] = record
        metadata = record.snapshot()
        if metadata.get('status') in {'completed', 'cancelled'}:
            return job_payload(record), 200
        cid = metadata.get('cid')
        rid = metadata.get('rid')
        if not cid or not rid:
            return {'error': {'message': '此 job 没有完整的 conversation CID/RID；不会重新生成。'}}, 409
        if job_id in job_tasks and not job_tasks[job_id].done():
            return {'error': {'message': 'job 仍在运行，请稍后查询。'}}, 409
        if job_id not in recovery_tasks:
            record.stage('recovery_poll', cid=cid, attempt=0)
            recovery_tasks[job_id] = asyncio.create_task(
                run_recovery(job_id, record, cid)
            )
        return job_payload(record), 202

    # Jobs that were running before this runtime instance are never retried implicitly.
    for directory in jobs_root.iterdir():
        if directory.is_dir() and (directory / 'metadata.json').exists():
            try:
                record = _JobJournal.load(directory)
                jobs[record.request_id] = record
                if record.snapshot().get('status') in {'queued', 'running'}:
                    record.stage('interrupted', reason='runtime_restarted')
            except Exception:
                continue

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self,*args): pass
        def send_json(self,data,status=200):
            encoded=json.dumps(data,ensure_ascii=False).encode()
            self.send_response(status); self.send_header('Content-Type','application/json'); self.send_header('Cache-Control','no-store'); self.send_header('Content-Length',str(len(encoded))); self.end_headers(); self.wfile.write(encoded)
        def authorized(self):
            return hmac.compare_digest(self.headers.get('Authorization',''),'Bearer '+s['local_api_key'])
        def route(self, body, raw_body=b'', parse_error=None):
            if not self.authorized(): self.send_json({'error':{'message':'本机认证失败。'}},401); return
            clean_path = self.path.split('?', 1)[0]
            if clean_path == '/health':
                app_pid = self.headers.get('X-StoryMentor-App-PID')
                if app_pid and app_pid.isdigit() and int(app_pid) > 0:
                    parent_holder['pid'] = int(app_pid)
                self.send_json({'service':'storymentor-gemini-web', 'adapter_version':'jobs-v1'}); return
            parts = clean_path.split('/')
            if clean_path == '/v1/requests' and self.command == 'GET':
                query = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
                digest = query.get('body_sha256', [''])[0]
                if not re.fullmatch(r'[0-9a-fA-F]{64}', digest):
                    self.send_json({'error': {'message': 'body_sha256 必须是 64 位十六进制。'}}, 400); return
                matches = find_request_records(REQUESTS_ROOT, digest)
                if not matches:
                    self.send_json({'error': {'message': '没有匹配的 request journal。'}}, 404); return
                self.send_json({'data': matches}); return
            if clean_path == '/v1/jobs' and self.command == 'POST':
                normalized_body_id = _normalize_job_id(body.get('job_id')) if isinstance(body, dict) else None
                if normalized_body_id is None or not isinstance(body.get('request'), dict):
                    self.send_json({'error': {'message': 'job body 必须包含有效 UUID job_id 和 request 对象。'}}, 400); return
                body = dict(body); body['job_id'] = normalized_body_id
                raw = json.dumps(body, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode()
                future = asyncio.run_coroutine_threadsafe(submit_job(normalized_body_id, body['request'], raw), loop)
                try:
                    result = future.result(timeout=10)
                    self.send_json(*result) if isinstance(result, tuple) else self.send_json(result)
                except concurrent.futures.TimeoutError:
                    self.send_json({'error': {'message': 'job 操作超时。'}}, 504)
                return
            if len(parts) >= 4 and parts[1] == 'v1' and parts[2] == 'jobs':
                raw_job_id = parts[3]
                job_id = _normalize_job_id(raw_job_id)
                if job_id is None: self.send_json({'error': {'message': 'job_id 格式无效。'}}, 400); return
                if len(parts) == 4 and self.command == 'GET':
                    record = jobs.get(job_id) or load_job(job_id)
                    if not record: self.send_json({'error': {'message': 'job 不存在。'}}, 404)
                    else: self.send_json(job_payload(record))
                    return
                if len(parts) == 4 and self.command == 'POST':
                    if not isinstance(body, dict) or _normalize_job_id(body.get('job_id')) != job_id or not isinstance(body.get('request'), dict):
                        self.send_json({'error': {'message': 'job body 必须包含匹配 job_id 和 request 对象。'}}, 400); return
                    body = dict(body); body['job_id'] = job_id
                    raw = json.dumps(body, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode()
                    future = asyncio.run_coroutine_threadsafe(submit_job(job_id, body['request'], raw), loop)
                elif len(parts) == 5 and parts[4] == 'cancel' and self.command == 'POST':
                    future = asyncio.run_coroutine_threadsafe(cancel_job(job_id), loop)
                elif len(parts) == 5 and parts[4] == 'recover' and self.command == 'POST':
                    future = asyncio.run_coroutine_threadsafe(recover_job(job_id), loop)
                else:
                    self.send_error(404); return
                try:
                    result = future.result(timeout=10)
                    self.send_json(*result) if isinstance(result, tuple) else self.send_json(result)
                except concurrent.futures.TimeoutError:
                    self.send_json({'error': {'message': 'job 操作超时。'}}, 504)
                return
            if clean_path not in ('/v1/models','/v1/chat/completions'): self.send_error(404); return
            journal = None
            if clean_path == '/v1/chat/completions':
                try:
                    journal = RequestJournal(raw_body)
                except Exception:
                    self.send_json({'error':{'message':'请求审计记录失败。'}},500)
                    return
                if parse_error:
                    journal.stage('failed', error_type=parse_error)
                    self.send_json({'error':{'message':'请求体不是合法 JSON。'}},400)
                    return
                if not isinstance(body,dict):
                    journal.stage('failed', error_type='InvalidJSONBody')
                    self.send_json({'error':{'message':'请求体必须是 JSON 对象。'}},400)
                    return
            journal.stage('queued') if journal else None
            _, handler_timeout, long_task = timeout_profile(self.headers.get(_LONG_TASK_HEADER))
            future=asyncio.run_coroutine_threadsafe(perform(clean_path,body,journal,long_task),loop)
            try:
                result=future.result(timeout=handler_timeout)
                if isinstance(result,tuple): self.send_json(*result)
                else: self.send_json(result)
            except concurrent.futures.TimeoutError:
                if journal:
                    journal.stage('cancelled', reason=f'handler_deadline_{handler_timeout}s')
                future.cancel(); self.send_json({'error':{'message':'Gemini 网页请求超时。'}},504)
        def do_GET(self): self.route({})
        def do_POST(self):
            n=int(self.headers.get('Content-Length','0'))
            if n<=0 or n>8_000_000: self.send_error(413); return
            raw_body=self.rfile.read(n)
            try: data=json.loads(raw_body)
            except Exception as exc:
                self.route(None, raw_body, type(exc).__name__)
                return
            if not isinstance(data,dict):
                self.route(data, raw_body, 'InvalidJSONBody')
                return
            self.route(data, raw_body)
    server=http.server.ThreadingHTTPServer(('127.0.0.1',port),Handler)
    server.daemon_threads=True
    async def cancel_background_tasks():
        tasks = [task for task in (*job_tasks.values(), *recovery_tasks.values()) if not task.done()]
        for task in tasks:
            task.cancel()
        if tasks:
            await asyncio.gather(*tasks, return_exceptions=True)

    def shutdown_runtime():
        future = asyncio.run_coroutine_threadsafe(cancel_background_tasks(), loop)
        try:
            future.result(timeout=10)
        except Exception:
            future.cancel()
        server.shutdown()

    def watch_parent():
        parent_gone_at = None
        while True:
            time.sleep(5)
            try:
                if parent_probe is not None:
                    if not parent_probe(): raise ProcessLookupError
                else:
                    os.kill(parent_holder['pid'], 0)
                parent_gone_at = None
            except ProcessLookupError:
                if job_tasks or recovery_tasks:
                    parent_gone_at = parent_gone_at or time.monotonic()
                    continue
                if parent_gone_at is None:
                    parent_gone_at = time.monotonic()
                if time.monotonic() - parent_gone_at >= _JOB_IDLE_SECONDS:
                    shutdown_runtime(); return
    threading.Thread(target=watch_parent,daemon=True).start()
    server.serve_forever()


if __name__=='__main__':
    try:
        if sys.argv[1]=='serve': serve(int(sys.argv[2]))
        else: start(int(sys.argv[2]))
    except Exception:
        print(json.dumps({'error':'Gemini 网页连接尚未就绪：请先导入登录会话，或重新安装本机连接组件。'}))
        sys.exit(1)
