import asyncio
import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest
import uuid

from playwright.async_api import async_playwright


ROOT = Path(__file__).parent
spec = importlib.util.spec_from_file_location("browser_runtime", ROOT / "runtime.py")
runtime = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runtime)


FIXTURE_HTML = """<!doctype html>
<html><body>
  <button id="smart-search" class="ds-toggle-button" aria-pressed="true">智能搜索</button>
  <button id="thinking" class="ds-toggle-button" aria-pressed="true">深度思考</button>
  <div id="composer-wrap"><div id="composer-inner">
    <textarea placeholder="给 DeepSeek 发送消息"></textarea>
    <button class="ds-button--primary ds-button--circle" type="button">发送</button>
  </div></div>
  <script>
    const textarea = document.querySelector('textarea');
    const button = document.querySelector('.ds-button--primary');
    const smartSearch = document.querySelector('#smart-search');
    smartSearch.addEventListener('click', () => {
      smartSearch.setAttribute('aria-pressed', smartSearch.getAttribute('aria-pressed') === 'true' ? 'false' : 'true');
    });
    button.addEventListener('click', () => {
      const user = document.createElement('div');
      user.className = 'ds-message';
      user.textContent = textarea.value;
      document.body.append(user);
      const marker = textarea.value.match(/【剧本工作室请求:([^;]+);内容:([^】]+)】/);
      if (marker) history.pushState({}, '', '/a/chat/s/' + marker[1]);
      textarea.value = '';
      button.classList.add('ds-button--disabled');
    });
    function restoreFixture() {
      const raw = localStorage.getItem('storymentor-fixture');
      if (!raw || !location.pathname.startsWith('/a/chat/s/')) return;
      const task = JSON.parse(raw);
      const user = document.createElement('div');
      user.className = 'ds-message';
      user.textContent = '【剧本工作室请求:' + task.requestID + ';内容:' + task.promptHash + '】';
      document.body.append(user);
      const answer = document.createElement('div');
      answer.className = 'ds-message';
      const content = document.createElement('div');
      content.className = 'ds-assistant-message-main-content';
      content.innerText = 'fixture answer';
      answer.append(content);
      const done = document.createElement('button');
      done.setAttribute('role', 'button');
      done.setAttribute('aria-label', 'Read aloud');
      answer.append(done);
      document.body.append(answer);
    }
    restoreFixture();
  </script>
</body></html>"""


def command(operation, request_id, prompt, prompt_hash, **extra):
    value = {
        "type": "request",
        "id": str(uuid.uuid4()),
        "provider": "deepSeekWeb",
        "operation": operation,
        "requestID": request_id,
        "promptHash": prompt_hash,
        "prompt": prompt,
        "sessionID": "",
        "tabURL": "",
    }
    value.update(extra)
    return value


class BrowserFixtureIntegrationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.temp = tempfile.TemporaryDirectory()
        runtime.APP_ROOT = Path(self.temp.name) / "browser-runtime"
        runtime.PRIVATE = runtime.APP_ROOT / "private"
        runtime.STATE_PATH = runtime.PRIVATE / "tasks.json"
        runtime._mkdirs()
        self.playwright = await async_playwright().start()
        self.browser = await self.playwright.chromium.launch(headless=True)
        self.context = await self.browser.new_context()
        self.app = runtime.BrowserRuntime()
        self.session = self.app.sessions["deepSeekWeb"]
        self.session.context = self.context
        self.session.playwright = None
        await self.context.route("https://chat.deepseek.com/**", self._route)

    async def asyncTearDown(self):
        await self.context.close()
        await self.browser.close()
        await self.playwright.stop()
        self.temp.cleanup()

    async def _route(self, route):
        await route.fulfill(status=200, content_type="text/html; charset=utf-8", body=FIXTURE_HTML)

    async def _append_answer(self, page, request_id, prompt_hash):
        await page.evaluate(
            """([requestID, promptHash]) => {
                localStorage.setItem('storymentor-fixture', JSON.stringify({requestID, promptHash}));
                const answer = document.createElement('div');
                answer.className = 'ds-message';
                const content = document.createElement('div');
                content.className = 'ds-assistant-message-main-content';
                content.innerText = 'fixture answer';
                answer.append(content);
                const done = document.createElement('button');
                done.setAttribute('role', 'button');
                done.setAttribute('aria-label', 'Read aloud');
                answer.append(done);
                document.body.append(answer);
            }""",
            [request_id, prompt_hash],
        )

    async def test_isolated_world_dom_round_trip_and_reload_recovery(self):
        request_id = str(uuid.uuid4())
        prompt = "fixture prompt"
        prompt_hash = hashlib.sha256(prompt.encode()).hexdigest()

        prepared = await self.app.command(command("prepare", request_id, prompt, prompt_hash))
        self.assertTrue(prepared["ok"], prepared)
        page = self.app.tasks[request_id]["page"]

        # This is a main-world decoy. The runtime must call the real handle in
        # its named isolated world, so the decoy response is never returned.
        await page.evaluate("window.StoryMentorDeepSeekContent = {handle: () => ({ok:false, error:'spoof'})}")

        filled = await self.app.command(command("fill", request_id, prompt, prompt_hash))
        self.assertTrue(filled["ok"], filled)
        sent = await self.app.command(command("send", request_id, prompt, prompt_hash))
        self.assertEqual(sent["status"], "submitted", sent)

        await page.evaluate(
            """([requestID, promptHash]) => {
                localStorage.setItem('storymentor-fixture', JSON.stringify({requestID, promptHash}));
                const answer = document.createElement('div');
                answer.className = 'ds-message';
                const content = document.createElement('div');
                content.className = 'ds-assistant-message-main-content';
                content.innerText = 'fixture answer';
                answer.append(content);
                const done = document.createElement('button');
                done.setAttribute('role', 'button');
                done.setAttribute('aria-label', 'Read aloud');
                answer.append(done);
                document.body.append(answer);
            }""",
            [request_id, prompt_hash],
        )
        running = await self.app.command(command("poll", request_id, prompt, prompt_hash))
        self.assertEqual(running["response"], "fixture answer", running)
        await asyncio.sleep(1.6)
        completed = await self.app.command(command("poll", request_id, prompt, prompt_hash))
        self.assertEqual(completed["status"], "completed", completed)
        self.assertEqual(completed["response"], "fixture answer", completed)

        await page.reload(wait_until="domcontentloaded")
        resumed = await self.app.command(command("poll", request_id, prompt, prompt_hash))
        self.assertEqual(resumed["response"], "fixture answer", resumed)
        self.assertNotEqual(resumed.get("error"), "spoof")

        # The worker's durable sendAttempted guard prevents a second click after
        # a reload, while read-only polling continues to use the marker.
        duplicate_send = await self.app.command(command("send", request_id, prompt, prompt_hash))
        self.assertEqual(duplicate_send["status"], "submitting", duplicate_send)
        self.assertEqual(await page.locator(".ds-message").count(), 2)

        # Recreate the worker object from its on-disk journal. The durable
        # sendAttempted bit still prevents a second click after a daemon restart.
        restarted = runtime.BrowserRuntime()
        restarted_session = restarted.sessions["deepSeekWeb"]
        restarted_session.context = self.context
        restarted_session.playwright = None
        restarted_send = await restarted.command(command("send", request_id, prompt, prompt_hash))
        self.assertEqual(restarted_send["status"], "submitting", restarted_send)
        user_message_count = 0
        for candidate in self.context.pages:
            user_message_count += await candidate.locator(".ds-message").evaluate_all(
                "nodes => nodes.filter(node => !node.querySelector('.ds-assistant-message-main-content')).length"
            )
        self.assertEqual(
            user_message_count,
            1,
        )

    async def test_wrong_url_is_rejected_and_unknown_recovery_never_sends(self):
        prompt = "read-only recovery"
        prompt_hash = hashlib.sha256(prompt.encode()).hexdigest()
        unknown = str(uuid.uuid4())

        wrong = await self.app.command(command(
            "poll", unknown, prompt, prompt_hash, tabURL="https://evil.example/a/chat/s/fixture"
        ))
        self.assertFalse(wrong["ok"], wrong)
        self.assertEqual(wrong["errorCode"], "missing_tab")
        self.assertNotIn(unknown, self.app.tasks)

        recovered = str(uuid.uuid4())
        result = await self.app.command(command(
            "poll", recovered, prompt, prompt_hash,
            tabURL="https://chat.deepseek.com/a/chat/s/fixture",
        ))
        self.assertFalse(result["ok"], result)
        self.assertEqual(result["errorCode"], "wrong_session")
        self.assertTrue(self.app.tasks[recovered]["sendAttempted"])
        self.assertEqual(await self.app.tasks[recovered]["page"].locator(".ds-message").count(), 0)

    async def test_single_page_reuses_session_and_blocks_inflight_overwrite(self):
        first_id = str(uuid.uuid4())
        first_prompt = "first fixture prompt"
        first_hash = hashlib.sha256(first_prompt.encode()).hexdigest()
        prepared = await self.app.command(command("prepare", first_id, first_prompt, first_hash))
        self.assertTrue(prepared["ok"], prepared)
        page = self.app.tasks[first_id]["page"]
        self.assertEqual(len(self.context.pages), 1)
        self.assertEqual(await page.locator("#smart-search").get_attribute("aria-pressed"), "false")
        self.assertEqual(await page.locator("#thinking").get_attribute("aria-pressed"), "true")
        await self.app.command(command("fill", first_id, first_prompt, first_hash))
        sent = await self.app.command(command("send", first_id, first_prompt, first_hash))
        self.assertEqual(sent["status"], "submitted", sent)
        self.assertTrue(page.url.startswith("https://chat.deepseek.com/a/chat/s/"))
        self.assertEqual(await page.locator("#smart-search").get_attribute("aria-pressed"), "false")
        self.assertEqual(await page.locator("#thinking").get_attribute("aria-pressed"), "true")
        await self._append_answer(page, first_id, first_hash)
        released = await self.app.command(command("release", first_id, first_prompt, first_hash))
        self.assertEqual(released["status"], "releasable", released)
        self.assertEqual(len(self.context.pages), 1)
        self.assertIs(self.app.sessions["deepSeekWeb"].page, page)
        self.assertNotIn(first_id, self.app.tasks)

        second_id = str(uuid.uuid4())
        second_prompt = "second fixture prompt"
        second_hash = hashlib.sha256(second_prompt.encode()).hexdigest()
        prepared = await self.app.command(command("prepare", second_id, second_prompt, second_hash))
        self.assertTrue(prepared["ok"], prepared)
        self.assertIs(self.app.tasks[second_id]["page"], page)
        self.assertEqual(len(self.context.pages), 1)
        self.assertEqual(await page.locator("#smart-search").get_attribute("aria-pressed"), "false")
        self.assertEqual(await page.locator("#thinking").get_attribute("aria-pressed"), "true")

        blocked_id = str(uuid.uuid4())
        blocked_prompt = "must remain pending"
        blocked_hash = hashlib.sha256(blocked_prompt.encode()).hexdigest()
        blocked = await self.app.command(command("prepare", blocked_id, blocked_prompt, blocked_hash))
        self.assertFalse(blocked["ok"], blocked)
        self.assertEqual(blocked["errorCode"], "browser_busy")
        self.assertNotIn(blocked_id, self.app.tasks)

        await self.app.command(command("fill", second_id, second_prompt, second_hash))
        sent = await self.app.command(command("send", second_id, second_prompt, second_hash))
        self.assertEqual(sent["status"], "submitted", sent)
        await self._append_answer(page, second_id, second_hash)
        released = await self.app.command(command("release", second_id, second_prompt, second_hash))
        self.assertEqual(released["status"], "releasable", released)
        self.assertEqual(len(self.context.pages), 1)


if __name__ == "__main__":
    unittest.main()
