import asyncio
import concurrent.futures
import importlib.util
import inspect
import hashlib
import json
import os
import stat
import tempfile
import unittest
import uuid
from pathlib import Path

from gemini_webapi import GeminiClient
from gemini_webapi.exceptions import APIError
from gemini_webapi.utils.decorators import running


RUNTIME_PATH = Path(__file__).with_name("runtime.py")
SPEC = importlib.util.spec_from_file_location("storymentor_gemini_runtime", RUNTIME_PATH)
assert SPEC and SPEC.loader
runtime = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(runtime)


class _SuccessClient:
    def __init__(self):
        self.attempts = 0
        self.calls = []
        self.public_kwargs = []
        self._running = True

    @running(retry=5)
    async def _generate(self, prompt, **kwargs):
        self.attempts += 1
        self.calls.append((prompt, kwargs))
        yield None

    async def generate_content_stream(self, prompt, **kwargs):
        self.public_kwargs.append(kwargs.copy())
        async for _ in self._generate(prompt, **kwargs):
            yield type("Output", (), {"text": "response"})()


class _FailingClient(_SuccessClient):
    @running(retry=5)
    async def _generate(self, prompt, **kwargs):
        self.attempts += 1
        if False:
            yield None
        raise APIError("synthetic failure")

    async def close(self):
        self._running = False


class _UnsupportedClient:
    def __init__(self):
        self.calls = 0

    async def _generate(self, prompt):
        if False:
            yield None

    async def generate_content_stream(self, prompt, **kwargs):
        self.calls += 1
        yield type("Output", (), {"text": "must not be reached"})()


class _StuckCloseClient:
    def __init__(self):
        self.release = asyncio.Event()

    async def close(self):
        await self.release.wait()


class RuntimeOneShotTests(unittest.IsolatedAsyncioTestCase):
    async def test_pinned_wrapper_signature_has_current_retry(self):
        vendor_parameters = inspect.signature(GeminiClient._generate, follow_wrapped=False).parameters
        self.assertIn("current_retry", vendor_parameters)
        client = _SuccessClient()
        parameters = inspect.signature(client._generate, follow_wrapped=False).parameters
        self.assertIn("current_retry", parameters)
        prompt = runtime.build_prompt(
            [
                {"role": "system", "content": "完整书稿内容只发送一次"},
                {"role": "user", "content": "保留全部消息顺序"},
            ]
        )
        result = await runtime.generate_once(client, prompt, model="test")
        self.assertEqual(result.text, "response")
        self.assertEqual(client.attempts, 1)
        self.assertEqual(client.calls[0][0], prompt)
        self.assertNotIn("current_retry", client.calls[0][1])
        self.assertEqual(client.public_kwargs[0]["current_retry"], 0)
        self.assertEqual(client.public_kwargs[0]["model"], "test")

    async def test_api_error_is_not_retried(self):
        client = _FailingClient()
        with self.assertRaises(APIError):
            await runtime.generate_once(client, "整本内容")
        self.assertEqual(client.attempts, 1)

    async def test_one_shot_failure_keeps_dispatch_and_failure_journal(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            client = _FailingClient()
            prompt = runtime.build_prompt(
                [{"role": "user", "content": "整本内容"}]
            )
            journal = runtime.RequestJournal(b'{"messages": []}')
            journal.stage("queued")
            journal.stage("model_ready")
            journal.prompt(prompt)
            journal.stage("provider_dispatch")
            with self.assertRaises(APIError):
                await runtime.generate_once(client, prompt)
            journal.stage("failed", error_type="APIError")
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(client.attempts, 1)
            self.assertEqual(metadata["attempts"], 1)
            self.assertEqual(metadata["current_stage"], "failed")
            self.assertEqual(metadata["stages"]["failed"]["error_type"], "APIError")
        runtime.REQUESTS_ROOT = old_root

    async def test_signature_mismatch_fails_closed_before_generation(self):
        client = _UnsupportedClient()
        with self.assertRaisesRegex(RuntimeError, "current_retry"):
            await runtime.generate_once(client, "整本内容")
        self.assertEqual(client.calls, 0)

    async def test_close_abandons_cancel_suppressing_client_within_bound(self):
        client = _StuckCloseClient()
        started = asyncio.get_running_loop().time()
        await runtime._close_client(client, timeout=0.01)
        elapsed = asyncio.get_running_loop().time() - started
        self.assertLess(elapsed, 0.5)

    def test_journal_preserves_exact_body_prompt_hash_and_stages(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            body = '{"messages":[{"role":"user","content":"整本内容"}]}'.encode(
                "utf-8"
            )
            prompt = "USER: 整本内容\n\nUSER: 只返回 JSON"
            journal = runtime.RequestJournal(body)
            for stage in (
                "queued",
                "client_initializing",
                "model_ready",
            ):
                journal.stage(stage)
            journal.prompt(prompt)
            journal.stage("provider_dispatch")
            journal.stage("response_received")

            self.assertEqual((journal.directory / "request.json").read_bytes(), body)
            self.assertEqual((journal.directory / "prompt.txt").read_text(), prompt)
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["body_bytes"], len(body))
            self.assertEqual(metadata["body_sha256"], hashlib.sha256(body).hexdigest())
            self.assertEqual(metadata["prompt_bytes"], len(prompt.encode("utf-8")))
            self.assertEqual(
                metadata["prompt_sha256"],
                hashlib.sha256(prompt.encode("utf-8")).hexdigest(),
            )
            self.assertEqual(metadata["attempts"], 1)
            self.assertEqual(metadata["attempt1"]["dispatches"], 1)
            self.assertFalse(metadata["attempt1"]["google_ack"])
            self.assertEqual(
                metadata["unsupported_generation_parameters"],
                ["max_tokens", "temperature"],
            )
            self.assertEqual(metadata["current_stage"], "response_received")
            self.assertEqual(
                set(metadata["stages"]),
                {
                    "received",
                    "queued",
                    "client_initializing",
                    "model_ready",
                    "provider_dispatch",
                    "response_received",
                },
            )
            self.assertNotIn(b"Authorization", (journal.directory / "request.json").read_bytes())
            self.assertEqual(stat.S_IMODE((journal.directory / "request.json").stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE((journal.directory / "prompt.txt").stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(journal.directory.stat().st_mode), 0o700)
        runtime.REQUESTS_ROOT = old_root

    def test_failed_stage_is_retained_against_stale_success(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            journal = runtime.RequestJournal(b"{}")
            journal.stage("failed", error_type="APIError")
            journal.stage("response_received")
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["current_stage"], "failed")
            self.assertEqual(metadata["stages"]["failed"]["error_type"], "APIError")
        runtime.REQUESTS_ROOT = old_root

    def test_cancelled_deadline_cannot_be_overwritten_by_stale_failure(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            journal = runtime.RequestJournal(b"{}")
            journal.stage("cancelled", reason="handler_deadline_590s")
            journal.stage("failed", error_type="TimeoutError")
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["current_stage"], "cancelled")
        runtime.REQUESTS_ROOT = old_root


class _FakeResponse:
    status_code = 200

    async def aiter_content(self, *args, **kwargs):
        yield b"first"
        yield b"second"


class _FakeStream:
    def __init__(self):
        self.calls = []

    async def __aenter__(self):
        self.calls.append("enter")
        return _FakeResponse()

    async def __aexit__(self, *exc):
        self.calls.append("exit")


class _FakeTransport:
    def __init__(self):
        self.stream_context = _FakeStream()

    def stream(self, method, url, **kwargs):
        self.stream_context.calls.append((method, url, kwargs))
        return self.stream_context


class _TransportClient(_SuccessClient):
    def __init__(self):
        super().__init__()
        self.transport = _FakeTransport()

    @property
    def _live_client(self):
        return self.transport

    async def generate_content_stream(self, prompt, **kwargs):
        self.public_kwargs.append(kwargs.copy())
        # Simulate the vendor's stream consumption without retaining payloads.
        async with self._live_client.stream("POST", "https://example.invalid", data={}) as response:
            async for _ in response.aiter_content():
                pass
        yield type("Output", (), {"text": "ok"})()


class RuntimeTransportTraceTests(unittest.IsolatedAsyncioTestCase):
    async def test_transport_trace_records_safe_milestones_and_bytes(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            journal = runtime.RequestJournal(b'{"messages":[]}')
            journal.stage("queued")
            journal.prompt("USER: body")
            journal.stage("provider_dispatch")
            client = _TransportClient()
            result = await runtime.generate_once(
                client,
                "USER: body",
                trace=runtime._GenerationTrace(journal),
                model="test",
            )
            self.assertEqual(result.text, "ok")
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["stages"]["http_status"]["status"], 200)
            self.assertIn("generation_started", metadata["stages"])
            self.assertIn("generate_post_started", metadata["stages"])
            self.assertEqual(metadata["stages"]["response_first_byte"]["bytes"], 5)
            self.assertIn("response_eof", metadata["stages"])
            self.assertEqual(metadata["response_bytes"], 11)
            self.assertEqual((journal.directory / "partial-response.txt").read_text(), "ok")
            self.assertEqual(metadata["answer_chars"], 2)
            request_call = client.transport.stream_context.calls[0]
            self.assertEqual(request_call[0], "POST")
            self.assertNotIn("headers", request_call[2])
            self.assertNotIn("url", metadata["stages"]["generate_post_started"])
            self.assertIn("enter", client.transport.stream_context.calls)
        runtime.REQUESTS_ROOT = old_root

    async def test_transport_probe_restores_stream_after_failure(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            journal = runtime.RequestJournal(b"{}")
            original = _TransportClient().transport.stream
            client = _TransportClient()
            original_bound = client.transport.stream
            class FailingTransportClient(_TransportClient):
                async def generate_content_stream(self, prompt, **kwargs):
                    async with self._live_client.stream("POST", "https://example.invalid") as response:
                        async for _ in response.aiter_content():
                            raise RuntimeError("synthetic")
                    yield None
            client = FailingTransportClient()
            with self.assertRaises(RuntimeError):
                await runtime.generate_once(client, "body", trace=runtime._GenerationTrace(journal))
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertNotIn("response_eof", metadata["stages"])
            self.assertIs(client.transport.stream, client.transport.stream)
            # A second call sees the original transport method, not a stacked probe.
            self.assertEqual(client.transport.stream.__func__, _FakeTransport.stream)
        runtime.REQUESTS_ROOT = old_root

class _AttachmentRecordingClient(_SuccessClient):
    async def generate_content_stream(self, prompt, **kwargs):
        self.public_kwargs.append(kwargs.copy())
        self.last_prompt = prompt
        self.last_files = kwargs.get("files")
        yield type("Output", (), {"text": "response"})()


class RuntimeAttachmentTests(unittest.TestCase):
    def test_attachment_is_single_generate_call_and_not_inline_duplicate(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            source = "正文 Markdown **原样保留**。" * 7000
            prompt = "SYSTEM: 分析\n<完整原稿>" + source + "</完整原稿>\nUSER: 给出结论"
            journal = runtime.RequestJournal(b"{}")
            provider_prompt, files = runtime.prepare_generation_prompt(prompt, journal)
            client = _AttachmentRecordingClient()
            result = asyncio.run(runtime.generate_once(client, provider_prompt, files=files, model="test"))
            self.assertEqual(result.text, "response")
            self.assertEqual(client.attempts, 0)
            self.assertEqual(len(client.public_kwargs), 1)
            self.assertEqual(client.last_files, files)
            self.assertNotIn(source, client.last_prompt)
            self.assertEqual(files[0].name, "source.txt")
            self.assertEqual(files[0].read_bytes().decode("utf-8"), source)
        runtime.REQUESTS_ROOT = old_root

    def test_large_single_manuscript_marker_uses_one_exact_attachment(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            source = ("原稿内容与对白。" * 7000)  # > 50k Unicode chars
            prompt = "SYSTEM: 只分析\n<完整原稿>" + source + "</完整原稿>\nUSER: 设计建议"
            journal = runtime.RequestJournal(b"{}")
            provider_prompt, files = runtime.prepare_generation_prompt(prompt, journal)
            self.assertEqual(len(files), 1)
            self.assertNotIn(source, provider_prompt)
            self.assertIn("唯一 source.txt 附件", provider_prompt)
            self.assertEqual(files[0].read_bytes().decode("utf-8"), source)
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["attachment"]["filename"], "source.txt")
            self.assertEqual(metadata["attachment"]["bytes"], len(source.encode("utf-8")))
            self.assertEqual(metadata["attachment"]["chars"], len(source))
            self.assertEqual(
                metadata["provider_prompt_sha256"],
                hashlib.sha256(provider_prompt.encode("utf-8")).hexdigest(),
            )
        runtime.REQUESTS_ROOT = old_root

    def test_small_or_ambiguous_markers_remain_verbatim(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            for prompt in (
                "<完整原稿>短稿</完整原稿>",
                "<完整原稿>" + ("x" * 50001) + "</完整原稿><完整原稿>重复</完整原稿>",
                "<完整原稿>未闭合",
            ):
                journal = runtime.RequestJournal(b"{}")
                provider_prompt, files = runtime.prepare_generation_prompt(prompt, journal)
                self.assertEqual(provider_prompt, prompt)
                self.assertEqual(files, [])
                self.assertFalse((journal.directory / "source.txt").exists())
        runtime.REQUESTS_ROOT = old_root


class RuntimeTimeoutProfileTests(unittest.TestCase):
    def test_only_exact_import_task_gets_long_budget(self):
        self.assertEqual(runtime.timeout_profile("analyzeImportedScript"), (1800, 1920, True))
        self.assertEqual(runtime.timeout_profile("analyzeImportedScript "), (540, 590, False))
        self.assertEqual(runtime.timeout_profile("writeEpisode"), (540, 590, False))
        self.assertEqual(runtime.timeout_profile(None), (540, 590, False))

    def test_journal_records_timeout_profile_without_header(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            journal = runtime.RequestJournal(b"{}")
            journal.budget(True)
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["timeout_profile"], "long_import_analysis")
            self.assertEqual(metadata["generation_timeout_seconds"], 1800)
            self.assertEqual(metadata["handler_timeout_seconds"], 1920)
            self.assertNotIn("X-StoryMentor-Task", metadata)
        runtime.REQUESTS_ROOT = old_root


class _TimeoutTarget:
    def __init__(self):
        self.timeout = 540
        self.watchdog_timeout = 540


class _TimeoutClient:
    def __init__(self):
        self.timeout = 540
        self.watchdog_timeout = 540
        self._live_client = _TimeoutTarget()


class RuntimeVendorTimeoutScopeTests(unittest.TestCase):
    def test_scope_restores_client_and_session_after_success(self):
        client = _TimeoutClient()
        with runtime._VendorTimeoutScope(client, 1800):
            self.assertEqual((client.timeout, client.watchdog_timeout), (1800, 1800))
            self.assertEqual((client._live_client.timeout, client._live_client.watchdog_timeout), (1800, 1800))
        self.assertEqual((client.timeout, client.watchdog_timeout), (540, 540))
        self.assertEqual((client._live_client.timeout, client._live_client.watchdog_timeout), (540, 540))

    def test_scope_restores_after_exception_and_cancellation(self):
        for raised in (RuntimeError("x"), asyncio.CancelledError()):
            client = _TimeoutClient()
            try:
                with runtime._VendorTimeoutScope(client, 1800):
                    raise raised
            except BaseException as error:
                self.assertIs(error, raised)
            self.assertEqual((client.timeout, client.watchdog_timeout), (540, 540))
            self.assertEqual((client._live_client.timeout, client._live_client.watchdog_timeout), (540, 540))

    def test_scope_can_bound_client_recovery_without_shortening_transport(self):
        client = _TimeoutClient()
        with runtime._VendorTimeoutScope(client, 300, live_seconds=7200):
            self.assertEqual((client.timeout, client.watchdog_timeout), (300, 300))
            self.assertEqual((client._live_client.timeout, client._live_client.watchdog_timeout), (7200, 7200))
        self.assertEqual((client.timeout, client.watchdog_timeout), (540, 540))
        self.assertEqual((client._live_client.timeout, client._live_client.watchdog_timeout), (540, 540))


class _EmptyStreamClient(_SuccessClient):
    async def generate_content_stream(self, prompt, **kwargs):
        self.public_kwargs.append(kwargs.copy())
        if False:
            yield None


class _PartialThenFailClient(_SuccessClient):
    async def generate_content_stream(self, prompt, **kwargs):
        self.public_kwargs.append(kwargs.copy())
        yield type("Output", (), {"text": "已经生成的部分"})()
        raise RuntimeError("synthetic stream failure")


class RuntimePartialResponseTests(unittest.IsolatedAsyncioTestCase):
    async def test_empty_stream_fails_closed(self):
        with self.assertRaisesRegex(RuntimeError, "no output"):
            await runtime.generate_once(_EmptyStreamClient(), "body")

    async def test_partial_response_is_retained_when_stream_fails(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            runtime.REQUESTS_ROOT = Path(temporary) / "requests"
            journal = runtime.RequestJournal(b"{}")
            with self.assertRaises(RuntimeError):
                await runtime.generate_once(
                    _PartialThenFailClient(), "body", trace=runtime._GenerationTrace(journal)
                )
            self.assertEqual(
                (journal.directory / "partial-response.txt").read_text(),
                "已经生成的部分",
            )
            metadata = json.loads((journal.directory / "metadata.json").read_text())
            self.assertEqual(metadata["answer_chars"], len("已经生成的部分"))
            self.assertNotIn("response_received", metadata["stages"])
        runtime.REQUESTS_ROOT = old_root


class RuntimeJobPersistenceTests(unittest.TestCase):
    def test_job_id_validation_and_canonical_request(self):
        valid = "123e4567-e89b-12d3-a456-426614174000"
        self.assertTrue(runtime._valid_job_id(valid))
        self.assertEqual(runtime._normalize_job_id(valid.upper()), valid)
        self.assertEqual(runtime._normalize_job_id(valid), valid)
        self.assertIsNone(runtime._normalize_job_id("123e4567-e89b-12d3-a456-42661417400Z"))
        self.assertFalse(runtime._valid_job_id("../../etc/passwd"))
        self.assertFalse(runtime._valid_job_id("not-a-uuid"))
        self.assertEqual(
            runtime._canonical_request({"b": 2, "a": "中文"}),
            runtime._canonical_request({"a": "中文", "b": 2}),
        )

    def test_job_journal_persists_partial_and_terminal_status(self):
        old_root = runtime.REQUESTS_ROOT
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary) / "jobs" / "123e4567-e89b-12d3-a456-426614174000"
            record = runtime._JobJournal(directory, b'{"job_id":"x"}')
            record.budget(True, generation_timeout=runtime._JOB_GENERATION_TIMEOUT)
            record.stage("running")
            record.partial_response("累计公开回复")
            record.stage("failed", error_type="TimeoutError")
            loaded = runtime._JobJournal.load(directory)
            payload = json.loads((directory / "metadata.json").read_text())
            self.assertEqual(payload["status"], "failed")
            self.assertEqual(payload["answer_chars"], 6)
            self.assertEqual((directory / "partial-response.txt").read_text(), "累计公开回复")
            self.assertEqual(loaded.snapshot()["generation_timeout_seconds"], 7200)
        runtime.REQUESTS_ROOT = old_root


class RuntimeRequestLookupTests(unittest.TestCase):
    def test_request_lookup_matches_only_exact_body_hash(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            body = b'{"messages":[{"content":"legacy"}]}'
            digest = hashlib.sha256(body).hexdigest()
            d = root / "legacy-1"
            d.mkdir()
            (d / "request.json").write_bytes(body)
            (d / "partial-response.txt").write_text("公开部分")
            (d / "metadata.json").write_text(json.dumps({"current_stage": "failed"}))
            result = runtime.find_request_records(root, digest)
            self.assertEqual(len(result), 1)
            self.assertEqual(result[0]["body_sha256"], digest)
            self.assertEqual(result[0]["text"], "公开部分")
            self.assertEqual(result[0]["status"], "failed")
            self.assertEqual(runtime.find_request_records(root, "0" * 63 + "x"), [])


class _Turn:
    def __init__(self, role, output): self.role, self.model_output = role, output


class _History:
    def __init__(self, turns): self.turns = turns


class _Output:
    def __init__(self, cid, rid, text): self.metadata, self.text = [cid, rid], text


class RuntimeJobRecoveryTests(unittest.TestCase):
    def test_recovery_requires_same_cid_and_recorded_rid(self):
        history = _History([
            _Turn('model', _Output('cid-1', 'rid-new', '新轮结果')),
            _Turn('model', _Output('cid-1', 'rid-old', '旧轮结果')),
            _Turn('user', None),
        ])
        self.assertEqual(runtime.select_recovery_model_turn(history, 'cid-1', 'rid-new').text, '新轮结果')
        self.assertIsNone(runtime.select_recovery_model_turn(history, 'cid-1', 'missing'))
        self.assertIsNone(runtime.select_recovery_model_turn(history, 'other', 'rid-new'))

    def test_restart_marks_job_interrupted_without_auto_task(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary) / '123e4567-e89b-12d3-a456-426614174000'
            record = runtime._JobJournal(directory, b'{"job_id":"x"}')
            record.stage('running')
            record.stage('interrupted', reason='runtime_restarted')
            loaded = runtime._JobJournal.load(directory)
            self.assertEqual(loaded.snapshot()['status'], 'interrupted')
            self.assertEqual(loaded.snapshot()['stages']['interrupted']['reason'], 'runtime_restarted')

    def test_recovery_poll_is_running_but_completed_is_immutable(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary) / '123e4567-e89b-12d3-a456-426614174000'
            record = runtime._JobJournal(directory, b'{"job_id":"x"}')
            record.stage('failed', error_type='TimeoutError')
            record.stage('recovery_poll', cid='c_1', attempt=0)
            self.assertEqual(record.snapshot()['status'], 'running')
            record.stage('response_received')
            record.stage('recovery_poll', cid='c_1', attempt=2)
            self.assertEqual(record.snapshot()['status'], 'completed')
            self.assertEqual(record.snapshot()['current_stage'], 'response_received')

    def test_recovery_does_not_complete_from_equal_or_shorter_partial(self):
        self.assertFalse(runtime.recovery_text_extends_partial('same', 'same'))
        self.assertFalse(runtime.recovery_text_extends_partial('short', 'shorter'))
        self.assertTrue(runtime.recovery_text_extends_partial('complete+', 'partial'))

    def test_recovery_accepts_equal_length_complete_cards_json_only(self):
        complete = '{"cards":[{"area":"characters","title":"A"}]}'
        self.assertTrue(runtime.is_complete_cards_json(complete))
        self.assertTrue(runtime.is_complete_cards_json(complete + ' '))
        self.assertFalse(runtime.is_complete_cards_json('{"cards":[{"title":"A"}]'))
        self.assertFalse(runtime.is_complete_cards_json('{"cards":[]}'))


import socket
import threading
import time
import urllib.error
import urllib.request


class _FakeModel:
    model_name = "gemini-argon"
    is_available = True


class _FakeOutput:
    metadata = ["cid-test", "rid-test"]
    text = '{"ok":true}'


class _FakeJobClient:
    generated = 0
    block = None

    def __init__(self, *_):
        self.timeout = 540
        self.watchdog_timeout = 540
        self._running = False

    async def init(self, **kwargs):
        self._running = True

    def list_models(self):
        return [_FakeModel()]

    async def _generate(self, *args, current_retry=None, **kwargs):
        if False:
            yield None

    async def generate_content_stream(self, prompt, **kwargs):
        type(self).generated += 1
        yield _FakeOutput()
        if type(self).block is not None:
            await asyncio.to_thread(type(self).block.wait)

    async def close(self):
        self._running = False


class _RecoveryJobClient(_FakeJobClient):
    snapshots = []
    reads = 0

    async def read_chat(self, cid):
        type(self).reads += 1
        if not type(self).snapshots:
            return None
        index = min(type(self).reads - 1, len(type(self).snapshots) - 1)
        return type(self).snapshots[index]


def _free_port():
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()
    return port


def _http_json(port, method, path, payload=None, key="test-key"):
    data = None if payload is None else json.dumps(payload, ensure_ascii=False).encode()
    request = urllib.request.Request(
        f"http://127.0.0.1:{port}{path}",
        data=data,
        method=method,
        headers={"Authorization": f"Bearer {key}", **({"Content-Type": "application/json"} if data else {})},
    )
    try:
        with urllib.request.urlopen(request, timeout=3) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read())


class RuntimeHTTPJobIntegrationTests(unittest.TestCase):
    def setUp(self):
        _FakeJobClient.generated = 0
        _FakeJobClient.block = None
        _RecoveryJobClient.generated = 0
        _RecoveryJobClient.block = None
        _RecoveryJobClient.reads = 0
        _RecoveryJobClient.snapshots = []

    def test_http_collection_idempotency_conflict_and_single_generation(self):
        port = _free_port()
        alive = [True]
        thread = threading.Thread(
            target=runtime.serve,
            kwargs={
                "parent": 1, "port": port,
                "session_data": {"psid": "p", "psidts": "t", "local_api_key": "test-key"},
                "vendor_factory": _FakeJobClient,
                "parent_probe": lambda: alive[0],
                "jobs_root_override": tempfile.mkdtemp(),
            }, daemon=True,
        )
        thread.start()
        for _ in range(30):
            try:
                if _http_json(port, "GET", "/health")[0] == 200: break
            except Exception: pass
            time.sleep(0.02)
        job_id = str(uuid.uuid4())
        uppercase_job_id = job_id.upper()
        request = {"model": "gemini-argon", "messages": [{"role": "user", "content": "x"}]}
        payload = {"job_id": uppercase_job_id, "request": request}
        statuses = []
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            statuses = list(pool.map(lambda _: _http_json(port, "POST", "/v1/jobs", payload)[0], range(2)))
        self.assertTrue(all(status in {200, 202} for status in statuses))
        for _ in range(300):
            status, result = _http_json(port, "GET", f"/v1/jobs/{job_id}")
            if result.get("status") == "completed": break
            time.sleep(0.02)
        self.assertEqual(result["status"], "completed")
        self.assertEqual(result["job_id"], job_id)
        self.assertEqual(_FakeJobClient.generated, 1)
        conflict = {"job_id": uppercase_job_id, "request": {"model": "gemini-argon", "messages": [{"role": "user", "content": "different"}]}}
        self.assertEqual(_http_json(port, "POST", "/v1/jobs", conflict)[0], 409)
        alive[0] = False

    def test_active_job_survives_parent_loss_and_cancel_reaches_terminal(self):
        port = _free_port()
        _FakeJobClient.block = threading.Event()
        alive = [True]
        dead_probe_count = [0]
        dead_probes = threading.Event()
        def parent_probe():
            if alive[0]:
                return True
            dead_probe_count[0] += 1
            if dead_probe_count[0] >= 5:
                dead_probes.set()
            return False
        thread = threading.Thread(target=runtime.serve, kwargs={
            "parent": 1, "port": port,
            "session_data": {"psid": "p", "psidts": "t", "local_api_key": "test-key"},
            "vendor_factory": _FakeJobClient, "parent_probe": parent_probe,
            "jobs_root_override": tempfile.mkdtemp(),
        }, daemon=True)
        thread.start()
        for _ in range(30):
            try:
                if _http_json(port, "GET", "/health")[0] == 200: break
            except Exception: pass
            time.sleep(0.02)
        job_id = str(uuid.uuid4())
        uppercase_job_id = job_id.upper()
        payload = {"job_id": uppercase_job_id, "request": {"model": "gemini-argon", "messages": [{"role": "user", "content": "long"}]}}
        self.assertIn(_http_json(port, "POST", "/v1/jobs", payload)[0], {200, 202})
        time.sleep(0.1)
        alive[0] = False
        # The production watcher polls every five seconds.  Wait for several
        # real dead-parent probes while the active job is still retained; a
        # short sleep here would only test the HTTP route, not lifecycle policy.
        self.assertTrue(dead_probes.wait(35), "parent watcher did not observe five dead probes")
        self.assertEqual(_http_json(port, "GET", f"/v1/jobs/{job_id}")[0], 200)
        self.assertIn(_http_json(port, "POST", f"/v1/jobs/{job_id}/cancel", {})[0], {200, 202})
        # asyncio cancellation cannot interrupt the worker thread used by the
        # fake stream; release it so the unittest process can exit cleanly.
        _FakeJobClient.block.set()
        for _ in range(30):
            _, result = _http_json(port, "GET", f"/v1/jobs/{job_id}")
            if result.get("status") == "cancelled": break
            time.sleep(0.02)
        self.assertEqual(result["status"], "cancelled")
        thread.join(20)
        self.assertFalse(thread.is_alive(), "inactive runtime did not exit after idle timeout")

    def test_http_recovery_reads_same_turn_and_never_generates_again(self):
        old_interval, old_max, old_read = (
            runtime._RECOVERY_POLL_INTERVAL,
            runtime._RECOVERY_MAX_SECONDS,
            runtime._RECOVERY_READ_TIMEOUT,
        )
        runtime._RECOVERY_POLL_INTERVAL = 0.01
        runtime._RECOVERY_MAX_SECONDS = 1
        runtime._RECOVERY_READ_TIMEOUT = 0.2
        root = tempfile.mkdtemp()
        job_id = str(uuid.uuid4())
        request = {"model": "gemini-argon", "messages": [{"role": "user", "content": "x"}]}
        raw = runtime._canonical_request({"job_id": job_id, "request": request})
        record = runtime._JobJournal(Path(root) / job_id, raw)
        record.output_metadata(["cid-recover", "rid-recover"])
        record.partial_response('{"cards":[{"title":"partial"}]')
        record.stage("failed", error_type="TimeoutError")
        _RecoveryJobClient.snapshots = [
            _History([_Turn("model", _Output("cid-recover", "rid-recover", '{"cards":[{"title":"partial"}]'))]),
            _History([_Turn("model", _Output("cid-recover", "rid-recover", '{"cards":[{"title":"complete"}]}'))]),
        ]
        port = _free_port(); alive = [True]
        thread = threading.Thread(target=runtime.serve, kwargs={
            "parent": 1, "port": port, "session_data": {"psid": "p", "psidts": "t", "local_api_key": "test-key"},
            "vendor_factory": _RecoveryJobClient, "parent_probe": lambda: alive[0],
            "jobs_root_override": root,
        }, daemon=True)
        thread.start()
        try:
            for _ in range(30):
                try:
                    if _http_json(port, "GET", "/health")[0] == 200: break
                except Exception: pass
                time.sleep(0.02)
            self.assertEqual(_http_json(port, "POST", f"/v1/jobs/{job_id}/recover", {})[0], 202)
            for _ in range(100):
                _, result = _http_json(port, "GET", f"/v1/jobs/{job_id}")
                if result.get("status") == "completed": break
                time.sleep(0.02)
            self.assertEqual(result["status"], "completed")
            self.assertEqual(result["text"], '{"cards":[{"title":"complete"}]}')
            self.assertEqual(_RecoveryJobClient.generated, 0)
            self.assertGreaterEqual(_RecoveryJobClient.reads, 2)
        finally:
            alive[0] = False
            thread.join(20)
            runtime._RECOVERY_POLL_INTERVAL, runtime._RECOVERY_MAX_SECONDS, runtime._RECOVERY_READ_TIMEOUT = old_interval, old_max, old_read


if __name__ == "__main__":
    unittest.main()
