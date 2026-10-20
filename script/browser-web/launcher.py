"""Short lived supervisor for the private Browser Web runtime.

The runtime itself is deliberately long lived. This helper starts it in the
background, waits for an authenticated health response, and then returns the
connection details to the caller.
"""
from __future__ import annotations

import fcntl
import hashlib
import http.client
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid

PORT = 4985
BASE_URL = f"http://127.0.0.1:{PORT}/v1"
READY_SECONDS = 15.0
RUNTIME_DIR = Path(os.environ.get("STORYMENTOR_BROWSER_RUNTIME", Path.home() / "Library/Application Support/剧本工作室/BrowserWeb"))
PRIVATE = RUNTIME_DIR / "private"
LOCK_PATH = PRIVATE / "launcher.lock"
PROCESS_PATH = PRIVATE / "process.json"
TOKEN_PATH = PRIVATE / "api.key"
LOG_PATH = PRIVATE / "runtime.log"


def _source_path(name: str) -> Path:
    installed = RUNTIME_DIR / name
    if installed.is_file():
        return installed
    return Path(__file__).resolve().parent / name


def runtime_version() -> str:
    digest = hashlib.sha256()
    for name in ("runtime.py", "content.js"):
        path = _source_path(name)
        digest.update(name.encode())
        digest.update(path.read_bytes())
    return digest.hexdigest()


def _mkdirs() -> None:
    RUNTIME_DIR.mkdir(mode=0o700, parents=True, exist_ok=True)
    PRIVATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(RUNTIME_DIR, 0o700)
    os.chmod(PRIVATE, 0o700)


def _write_json(path: Path, value: object) -> None:
    temporary = path.with_name(f".{path.name}.{uuid.uuid4().hex}.tmp")
    with open(temporary, "w", encoding="utf-8", opener=lambda p, f: os.open(p, f, 0o600)) as handle:
        json.dump(value, handle, ensure_ascii=False, sort_keys=True)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temporary, path)
    os.chmod(path, 0o600)


def _read_json(path: Path) -> dict | None:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        return value if isinstance(value, dict) else None
    except (FileNotFoundError, OSError, json.JSONDecodeError):
        return None


def _pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def _commandline_owned(pid: int) -> bool:
    try:
        output = subprocess.check_output(["ps", "-p", str(pid), "-o", "command="], text=True, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        return False
    return "runtime.py" in output and str(RUNTIME_DIR) in output


def _api_key() -> str | None:
    try:
        value = TOKEN_PATH.read_text(encoding="utf-8").strip()
        mode = TOKEN_PATH.stat().st_mode & 0o777
        return value if value and mode & 0o077 == 0 else None
    except (FileNotFoundError, OSError):
        return None


def _health(key: str, timeout: float = 0.5) -> dict | None:
    request = urllib.request.Request(
        BASE_URL + "/health", headers={"Authorization": "Bearer " + key}
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            value = json.loads(response.read())
        return value if isinstance(value, dict) else None
    except (OSError, ValueError, urllib.error.URLError):
        return None


def _terminate_owned(pid: int) -> None:
    if not _pid_alive(pid):
        return
    if not _commandline_owned(pid):
        raise RuntimeError("记录的 helper PID 命令行不属于 BrowserWeb，拒绝终止。")
    os.kill(pid, signal.SIGTERM)
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline and _pid_alive(pid):
        time.sleep(0.1)
    if _pid_alive(pid):
        raise RuntimeError("旧 BrowserWeb helper 未在安全期限内退出。")


def _existing_or_none(version: str) -> dict | None:
    record = _read_json(PROCESS_PATH)
    if not record or not isinstance(record.get("pid"), int):
        return None
    pid = record["pid"]
    if not _pid_alive(pid):
        return None
    key = _api_key()
    health = _health(key) if key else None
    if not health:
        raise RuntimeError("已有进程占用 BrowserWeb 记录的 PID，但旧版没有可验证的 health；拒绝强杀。")
    if health.get("version") != record.get("version"):
        raise RuntimeError("已有 BrowserWeb helper 的记录与 health 版本不一致，拒绝强杀。")
    if health.get("version") == version:
        return {"apiKey": key, "baseURL": BASE_URL}
    _terminate_owned(pid)
    return None


def _start_runtime(app_pid: str, version: str) -> dict:
    python = RUNTIME_DIR / ".venv/bin/python"
    runtime = RUNTIME_DIR / "runtime.py"
    if not python.is_file() or not runtime.is_file():
        raise RuntimeError("BrowserWeb 尚未安装。")
    log = LOG_PATH.open("ab", buffering=0)
    os.chmod(LOG_PATH, 0o600)
    env = os.environ.copy()
    env["STORYMENTOR_BROWSER_RUNTIME"] = str(RUNTIME_DIR)
    env["PLAYWRIGHT_BROWSERS_PATH"] = str(RUNTIME_DIR / "browsers")
    child = subprocess.Popen(
        [str(python), str(runtime), "serve", app_pid],
        cwd=str(RUNTIME_DIR), env=env, stdin=subprocess.DEVNULL,
        stdout=log, stderr=log, start_new_session=True, close_fds=True,
    )
    log.close()
    _write_json(PROCESS_PATH, {"pid": child.pid, "version": version, "startedAt": time.time()})
    try:
        deadline = time.monotonic() + READY_SECONDS
        while time.monotonic() < deadline:
            key = _api_key()
            if key:
                health = _health(key)
                if health and health.get("ok") is True and health.get("version") == version:
                    return {"apiKey": key, "baseURL": BASE_URL}
            if child.poll() is not None:
                raise RuntimeError("BrowserWeb runtime 在 readiness 前退出；详见 private/runtime.log。")
            time.sleep(0.2)
        raise RuntimeError("BrowserWeb runtime 在 15 秒内未通过 health readiness。")
    except Exception:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=5)
        raise


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] != "start" or not argv[1].isdigit():
        print("usage: launcher.py start <appPID>", file=sys.stderr)
        return 2
    _mkdirs()
    with LOCK_PATH.open("a+") as lock:
        os.chmod(LOCK_PATH, 0o600)
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        version = runtime_version()
        try:
            result = _existing_or_none(version) or _start_runtime(argv[1], version)
        except Exception as exc:
            print(str(exc), file=sys.stderr)
            return 1
        print(json.dumps(result, ensure_ascii=False), flush=True)
        return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
