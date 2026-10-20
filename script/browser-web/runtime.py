"""Private headed Chromium bridge for DeepSeek and Gemini web sessions.

This process owns its Playwright profiles and never imports cookies from Safari
or Chrome. It exposes only an authenticated loopback HTTP command endpoint.
"""
from __future__ import annotations

import asyncio
import hashlib
import hmac
import http.server
import json
import os
import signal
from pathlib import Path
import secrets
import sys
import threading
import time
import uuid
from urllib.parse import urlparse

try:
    from playwright.async_api import async_playwright, Error as PlaywrightError
except ImportError:  # unit tests can validate protocol helpers without Playwright
    async_playwright = None
    class PlaywrightError(Exception):
        pass

ROOT = Path(__file__).resolve().parent
APP_ROOT = Path(os.environ.get("STORYMENTOR_BROWSER_RUNTIME", Path.home() / "Library/Application Support/剧本工作室/BrowserWeb"))
PRIVATE = APP_ROOT / "private"
STATE_PATH = PRIVATE / "tasks.json"
TOKEN_PATH = PRIVATE / "api.key"
CONTENT_PATH = ROOT / "content.js"
PORT = 4985
BASE_URL = f"http://127.0.0.1:{PORT}/v1"
MAX_BODY = 4 * 1024 * 1024
PROVIDERS = {
    "deepSeekWeb": ("https://chat.deepseek.com/", "https://chat.deepseek.com"),
    "geminiSafari": ("https://gemini.google.com/app", "https://gemini.google.com"),
}
RUNTIME_VERSION = hashlib.sha256(b"runtime.py" + Path(__file__).read_bytes() + b"content.js" + CONTENT_PATH.read_bytes()).hexdigest()
os.umask(0o077)


class CommandError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code


def allowed_url(provider: str, url: str) -> bool:
    parsed = urlparse(url)
    return (parsed.scheme == "https" and parsed.netloc == urlparse(PROVIDERS[provider][0]).netloc
            and not parsed.username and not parsed.password)


def conversation_url(provider: str, url: str) -> bool:
    if not allowed_url(provider, url):
        return False
    path = urlparse(url).path
    return path.startswith("/a/chat/s/") if provider == "deepSeekWeb" else path.startswith("/app/") and len(path) > 5


def _mkdirs() -> None:
    PRIVATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(APP_ROOT, 0o700)
    os.chmod(PRIVATE, 0o700)


def _atomic_json(path: Path, value: object) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.{uuid.uuid4().hex}.tmp")
    with open(temporary, "w", encoding="utf-8", opener=lambda p, f: os.open(p, f, 0o600)) as handle:
        json.dump(value, handle, ensure_ascii=False, sort_keys=True)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)
    os.chmod(path, 0o600)


def _load_tasks() -> dict[str, dict]:
    try:
        with STATE_PATH.open(encoding="utf-8") as handle:
            value = json.load(handle)
        return value if isinstance(value, dict) else {}
    except FileNotFoundError:
        return {}


def _valid_uuid(value: object) -> bool:
    try:
        uuid.UUID(str(value))
        return True
    except (ValueError, AttributeError, TypeError):
        return False


def _valid_hash(value: object) -> bool:
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdefABCDEF" for c in value)


def validate_command(command: object) -> tuple[bool, str]:
    if not isinstance(command, dict):
        return False, "invalid_request"
    if command.get("type") != "request" or not _valid_uuid(command.get("id")):
        return False, "invalid_request"
    provider = command.get("provider")
    if provider not in PROVIDERS:
        return False, "invalid_provider"
    operation = command.get("operation")
    if operation not in {"open", "probe", "prepare", "fill", "send", "poll", "release"}:
        return False, "invalid_operation"
    if operation not in {"open", "probe"} and (not _valid_uuid(command.get("requestID")) or not _valid_hash(command.get("promptHash"))):
        return False, "invalid_request"
    if not isinstance(command.get("prompt", ""), str):
        return False, "invalid_request"
    for key in ("tabURL", "sessionID"):
        if not isinstance(command.get(key, ""), str):
            return False, "invalid_request"
    if operation in {"prepare", "fill", "send"}:
        digest = hashlib.sha256(command.get("prompt", "").encode("utf-8")).hexdigest()
        if digest != command.get("promptHash"):
            return False, "invalid_request"
    return True, ""


def _result(command: dict, *, ok: bool, status: str | None = None, response: str | None = None,
            error_code: str | None = None, error: str | None = None, **extra) -> dict:
    value = {
        "ok": ok,
        "operation": command.get("operation", ""),
        "status": status,
        "composerObserved": extra.pop("composerObserved", None),
        "tabURL": extra.pop("tabURL", None),
        "sessionID": extra.pop("sessionID", None),
        "response": response,
        "errorCode": error_code,
        "error": error,
        "requestID": command.get("requestID", ""),
        "promptHash": command.get("promptHash", ""),
        "modelLabel": extra.pop("modelLabel", None),
    }
    value.update(extra)
    return value


class ProviderSession:
    def __init__(self, provider: str, profile: Path, source: str):
        self.provider = provider
        self.profile = profile
        self.source = source
        self.origin = PROVIDERS[provider][1]
        self.context = None
        self.cdp: dict[object, object] = {}
        self.lock = asyncio.Lock()
        self.login_page = None
        self.page = None
        self.active_request = None

    async def ensure(self):
        if async_playwright is None:
            raise RuntimeError("Playwright 未安装。请运行 install_browser_web.sh。")
        if self.context is None:
            self.profile.mkdir(mode=0o700, parents=True, exist_ok=True)
            os.chmod(self.profile, 0o700)
            if not hasattr(self, "playwright"):
                self.playwright = await async_playwright().start()
            self.context = await self.playwright.chromium.launch_persistent_context(
                user_data_dir=str(self.profile), headless=False
            )
            context = self.context
            context.on("close", lambda _: self._context_closed(context))
        return self.context

    def _context_closed(self, context):
        if self.context is context:
            self.context = None
            self.cdp.clear()
            self.login_page = None
            self.page = None

    async def new_page(self, url: str | None = None):
        context = await self.ensure()
        page = self.page
        if page is None or page.is_closed():
            page = context.pages[0] if context.pages else await context.new_page()
            self.page = page
            page.on("close", lambda _: self.cdp.pop(page, None))
            # Only this private profile is affected. Chrome starts with a blank
            # tab; reuse it instead of accumulating one tab for every task.
            for extra in list(context.pages):
                if extra is not page:
                    await extra.close()
        await self._install_world(page)
        if url and page.url != url:
            await page.goto(url, wait_until="domcontentloaded", timeout=45_000)
            await self._install_world(page)
        return page

    async def _install_world(self, page):
        # The content script is evaluated in a named isolated world. The init
        # script covers subsequent navigations; this call covers the current doc.
        value = self.cdp.get(page)
        session = value[0] if isinstance(value, tuple) else value
        if session is None:
            session = await self.context.new_cdp_session(page)
            self.cdp[page] = session
            await session.send("Page.enable")
            await session.send("Page.addScriptToEvaluateOnNewDocument", {
                "source": self.source, "worldName": "StoryMentorBrowserBridge"
            })
        frame_tree = await session.send("Page.getFrameTree")
        frame_id = frame_tree["frameTree"]["frame"]["id"]
        created = await session.send("Page.createIsolatedWorld", {
            "frameId": frame_id, "worldName": "StoryMentorBrowserBridge", "grantUniveralAccess": False
        })
        self.cdp[page] = (session, created["executionContextId"])
        # Init scripts run only on subsequent navigation. Attach to an existing
        # document too, without resetting a live request's duplicate-send guard.
        await session.send("Runtime.evaluate", {
            "expression": "if (!window.StoryMentorDeepSeekContent) {" + self.source + "\n}",
            "contextId": created["executionContextId"], "returnByValue": True
        })

    async def evaluate(self, page, command: dict) -> dict:
        # Navigation invalidates context IDs. Obtain the current main-frame
        # isolated world for every operation; never retry a mutating evaluation.
        if not allowed_url(self.provider, page.url):
            raise CommandError("login_required", "请在独立浏览器中完成登录或验证。")
        await self._install_world(page)
        value = self.cdp[page]
        session, context_id = value
        expression = "window.StoryMentorDeepSeekContent.handle(" + json.dumps(command, ensure_ascii=False) + ")"
        evaluated = await session.send("Runtime.evaluate", {
            "expression": expression, "contextId": context_id, "returnByValue": True, "awaitPromise": True
        })
        result = evaluated.get("result", {})
        if "value" not in result or not isinstance(result["value"], dict):
            raise CommandError("disconnected", "网页已导航或连接变化；原请求保留，恢复时只读取。")
        return result["value"]

    async def close(self):
        if self.context:
            await self.context.close()
            self.context = None
        if hasattr(self, "playwright"):
            await self.playwright.stop()
            del self.playwright


class BrowserRuntime:
    def __init__(self):
        _mkdirs()
        source = CONTENT_PATH.read_text(encoding="utf-8")
        self.tasks = _load_tasks()
        self.sessions = {
            name: ProviderSession(name, APP_ROOT / name / "profile", source)
            for name in PROVIDERS
        }
        self.task_lock = asyncio.Lock()
        self.tracked_pages = set()
        for request_id, task in self.tasks.items():
            if task.get("ownsPage") and task.get("provider") in self.sessions:
                self.sessions[task["provider"]].active_request = request_id

    def save(self):
        serializable = {
            request_id: {key: value for key, value in task.items() if key != "page"}
            for request_id, task in self.tasks.items()
        }
        _atomic_json(STATE_PATH, serializable)

    def _track(self, request_id: str, task: dict, page):
        task["page"] = page
        session = self.sessions[task["provider"]]
        session.active_request = request_id
        task["ownsPage"] = True
        if page in self.tracked_pages:
            return
        self.tracked_pages.add(page)

        def navigation(frame):
            owner = self.tasks.get(session.active_request)
            if owner and frame == page.main_frame and allowed_url(session.provider, page.url):
                owner["tabURL"] = page.url
                self.save()

        page.on("framenavigated", navigation)

    async def _page_for_task(self, task: dict, command: dict):
        session = self.sessions[task["provider"]]
        if session.active_request and session.active_request != command["requestID"]:
            raise CommandError("browser_busy", "当前网页仍有未完成任务；请先继续读取原任务。")
        page = task.get("page")
        if page is not None and not page.is_closed():
            if not allowed_url(task["provider"], page.url):
                raise CommandError("login_required", "请在原任务浏览器页面完成登录或验证，未重新发送。")
            return session, page
        url = task.get("tabURL", "")
        supplied = command.get("tabURL", "")
        if not conversation_url(task["provider"], url) and conversation_url(task["provider"], supplied):
            url = supplied
        if command["operation"] == "poll" and not conversation_url(task["provider"], url):
            # A crash before the first conversation URL was saved is ambiguous.
            # Do not open a blank page and present it as a recovered request.
            context = await session.ensure()
            for candidate in context.pages:
                if candidate.is_closed() or not allowed_url(task["provider"], candidate.url):
                    continue
                result = await session.evaluate(candidate, command)
                if result.get("ok"):
                    self._track(command["requestID"], task, candidate)
                    return session, candidate
            raise CommandError("missing_tab", "原任务会话地址尚未保存；请打开原对话后继续读取，没有重新发送。")
        if not allowed_url(task["provider"], url):
            raise CommandError("wrong_site", "原任务地址与提供方不匹配。")
        page = await session.new_page(url)
        self._track(command["requestID"], task, page)
        return session, page

    async def _probe(self, command: dict):
        session = self.sessions[command["provider"]]
        async with session.lock:
            await session.ensure()
            page = session.page
            if page is None or page.is_closed():
                page = await session.new_page(PROVIDERS[command["provider"]][0])
            if command["operation"] == "open":
                await page.bring_to_front()
                return _result(command, ok=True, status="opened", tabURL=page.url)
            if not allowed_url(command["provider"], page.url):
                return _result(command, ok=False, composerObserved=False,
                               error_code="login_required", error="请在独立浏览器完成网页登录或验证。")
            result = await session.evaluate(page, {**command, "operation": "probe"})
            return {**result, "operation": command["operation"]}

    async def command(self, command: dict) -> dict:
        if not isinstance(command, dict):
            return _result({}, ok=False, error_code="invalid_request", error="请求格式无效。")
        command = dict(command)
        command.setdefault("type", "request")
        command.setdefault("id", str(uuid.uuid4()))
        valid, code = validate_command(command)
        if not valid:
            return _result(command, ok=False, error_code=code, error="请求格式无效。")
        provider, operation = command["provider"], command["operation"]
        if provider == "deepSeekWeb":
            command["disableSearch"] = True
        if operation in {"open", "probe"}:
            return await self._probe(command)
        async with self.task_lock:
            request_id = command["requestID"]
            task = self.tasks.get(request_id)
            if task and (task.get("promptHash") != command["promptHash"] or task.get("provider") != provider):
                return _result(command, ok=False, error_code="occupied", error="原任务标识与网页会话不一致。")
            session = self.sessions[provider]
            async with session.lock:
                if session.active_request and session.active_request != request_id:
                    return _result(command, ok=False, error_code="browser_busy", error="当前网页仍有未完成任务；请先继续读取原任务。")
                if operation == "prepare" and task is None:
                    if session.page is not None and not session.page.is_closed() and allowed_url(provider, session.page.url):
                        safe = await session.evaluate(session.page, {**command, "operation": "canReset"})
                        if not safe.get("ok"):
                            return safe
                    page = await session.new_page(PROVIDERS[provider][0])
                    # A same-origin navigation preserves window.name. Reset the
                    # bridge only after verifying this is an empty new chat.
                    selector = "textarea" if provider == "deepSeekWeb" else 'div.ql-editor[contenteditable="true"][role="textbox"]'
                    if allowed_url(provider, page.url) and "/sign_in" not in page.url:
                        try:
                            await page.locator(selector).first.wait_for(state="visible", timeout=10_000)
                        except PlaywrightError:
                            pass
                    reset = await session.evaluate(page, {**command, "operation": "resetSession"})
                    if not reset.get("ok"):
                        return reset
                    task = {"provider": provider, "promptHash": command["promptHash"],
                            "tabURL": page.url, "submitted": False, "sendAttempted": False}
                    self.tasks[request_id] = task
                    self._track(request_id, task, page)
                    self.save()
                elif task is None:
                    # The app's durable request can recover the worker journal,
                    # but only for a read of an exact known conversation URL.
                    if operation != "poll" or not conversation_url(provider, command.get("tabURL", "")):
                        return _result(command, ok=False, error_code="missing_tab", error="找不到原任务专用页面，未重新发送。")
                    task = {"provider": provider, "promptHash": command["promptHash"],
                            "tabURL": command["tabURL"], "submitted": True, "sendAttempted": True}
                    self.tasks[request_id] = task
                else:
                    page = None
                if operation != "prepare" or page is None:
                    _, page = await self._page_for_task(task, command)
                if operation == "send":
                    if task.get("sendAttempted"):
                        return _result(command, ok=True, status="submitting", tabURL=page.url,
                                       sessionID="StoryMentor:" + request_id)
                    # Persist intent BEFORE clicking. A lost CDP/HTTP response
                    # cannot cause a second click, including after daemon restart.
                    task["sendAttempted"] = True
                    self.save()
                result = await session.evaluate(page, command)
                if operation == "prepare":
                    deadline = time.monotonic() + 10
                    while result.get("status") == "configuring" and time.monotonic() < deadline:
                        await asyncio.sleep(0.1)
                        result = await session.evaluate(page, command)
                    if result.get("status") == "configuring":
                        return _result(command, ok=False, error_code="search_control_unavailable",
                                       error="无法确认智能搜索已关闭，已暂停发送。")
                if allowed_url(provider, page.url):
                    task["tabURL"] = page.url
                if operation == "send" and result.get("ok"):
                    task["submitted"] = True
                if operation == "send" and not result.get("ok") and result.get("errorCode") in {"not_prepared", "submit_unavailable", "wrong_session", "wrong_site", "search_control_unavailable"}:
                    # These script errors are emitted before a click; an explicit
                    # future attempt is safe. Unknown outcomes keep the guard.
                    task["sendAttempted"] = False
                if operation == "release" and result.get("ok"):
                    # Keep the sole page. The next prepare navigates this page
                    # to a new conversation after checking for unsent user text.
                    session.active_request = None
                    self.tasks.pop(request_id, None)
                self.save()
                return result


class Handler(http.server.BaseHTTPRequestHandler):
    runtime: BrowserRuntime
    api_key: str
    loop: asyncio.AbstractEventLoop
    app_pid: int = 0

    def log_message(self, *_):
        return

    def _reply(self, status: int, value: dict):
        body = json.dumps(value, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _authorized(self):
        return (self.client_address[0] == "127.0.0.1"
                and self.headers.get("Host") == f"127.0.0.1:{PORT}"
                and self.headers.get("Origin") is None
                and hmac.compare_digest(self.headers.get("Authorization", ""), "Bearer " + self.api_key))

    def do_GET(self):
        if self.path != "/v1/health" or not self._authorized():
            self._reply(401, {"ok": False}); return
        self._reply(200, {"ok": True, "version": RUNTIME_VERSION})

    def do_POST(self):
        if self.headers.get("Origin") is not None:
            self._reply(403, {"ok": False, "errorCode": "forbidden_origin", "error": "仅允许本机请求。"}); return
        if not self._authorized() or self.path != "/v1/command":
            self._reply(401, {"ok": False, "errorCode": "unauthorized", "error": "未授权。"}); return
        try:
            length = int(self.headers.get("Content-Length", "-1"))
        except ValueError:
            length = -1
        if length < 0 or length > MAX_BODY:
            self._reply(413, {"ok": False, "errorCode": "body_too_large", "error": "请求过大。"}); return
        command = {}
        future = None
        try:
            command = json.loads(self.rfile.read(length))
            future = asyncio.run_coroutine_threadsafe(self.runtime.command(command), self.loop)
            result = future.result(55)
            self._reply(200, result)
        except Exception as exc:
            if future is not None:
                future.cancel()
            code = "page_timeout" if isinstance(exc, (TimeoutError, asyncio.TimeoutError)) else "disconnected"
            message = "独立浏览器页面暂时无响应；原请求保留，恢复时只读取。"
            if isinstance(exc, CommandError):
                code, message = exc.code, str(exc)
            if isinstance(exc, (json.JSONDecodeError, UnicodeDecodeError)):
                code, message = "invalid_request", "请求格式无效。"
            self._reply(200, _result(command if isinstance(command, dict) else {}, ok=False, error_code=code, error=message))


async def serve(app_pid: str):
    if not CONTENT_PATH.is_file():
        raise SystemExit("找不到 content.js")
    _mkdirs()
    token = secrets.token_urlsafe(48)
    runtime = BrowserRuntime()
    loop = asyncio.get_running_loop()
    Handler.runtime, Handler.api_key, Handler.loop = runtime, token, loop
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    # Bind before publishing credentials: a second daemon must never overwrite
    # the token of an existing listener when the port is already occupied.
    TOKEN_PATH.write_text(token, encoding="utf-8")
    os.chmod(TOKEN_PATH, 0o600)
    thread = threading.Thread(target=server.serve_forever, name="browser-web-http", daemon=True)
    thread.start()
    stop = asyncio.Event()
    for signum in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(signum, stop.set)
    try:
        await stop.wait()
    finally:
        await asyncio.to_thread(server.shutdown)
        server.server_close()
        await asyncio.gather(*(s.close() for s in runtime.sessions.values()), return_exceptions=True)


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] != "serve" or not argv[1].isdigit():
        print("usage: runtime.py serve <appPID>", file=sys.stderr)
        return 2
    try:
        asyncio.run(serve(argv[1]))
    except KeyboardInterrupt:
        return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
