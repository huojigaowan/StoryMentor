/* global safari */
(function () {
  "use strict";

  const VALID_ORIGIN = "https://chat.deepseek.com";
  const REQUEST_NAME = "StoryMentorDeepSeekRequest";
  const RESPONSE_NAME = "StoryMentorDeepSeekResponse";
  const HELLO_NAME = "StoryMentorDeepSeekHello";
  const HEARTBEAT_NAME = "StoryMentorDeepSeekHeartbeat";
  const PAGE_ID = typeof crypto !== "undefined" && crypto.randomUUID ? crypto.randomUUID() : "page-" + Math.random().toString(36).slice(2);
  let active = null;
  let observer = null;
  let stableTimer = null;
  let heartbeatTimer = null;
  let stopped = false;
  let searchDisableRequestedAt = 0;

  function providerConfig(provider) {
    if (provider === "geminiSafari") return {
      origin: "https://gemini.google.com", label: "Gemini",
      composer: 'div.ql-editor[contenteditable="true"][role="textbox"]',
      user: "user-query", assistant: "model-response", message: "user-query,model-response", answer: "message-content"
    };
    if (provider === "deepSeekWeb" || !provider) return {
      origin: "https://chat.deepseek.com", label: "DeepSeek",
      composer: "textarea", user: ".ds-message", assistant: ".ds-assistant-message-main-content", message: ".ds-message",
      answer: ".ds-assistant-message-main-content"
    };
    return null;
  }
  function currentConfig() { return providerConfig(active?.provider || window.__storyMentorProvider || "deepSeekWeb"); }
  function visible(element) {
    if (!element || element.hidden || element.getAttribute?.("aria-hidden") === "true") return false;
    if (typeof element.checkVisibility === "function") return element.checkVisibility();
    if (typeof element.getClientRects === "function") return element.getClientRects().length > 0;
    return true;
  }
  function geminiComposerLabel(element) {
    const label = (element.getAttribute("aria-label") || "").replace(/\s+/g, " ").trim();
    return /^(?:为|為)\s*Gemini\s*(?:输入|輸入)\s*提示$|^Enter a prompt for Gemini$|^Ask Gemini$|^Enter a prompt here$/i.test(label);
  }

  function response(request, value) {
    return { pageID: PAGE_ID, id: request.id || request.commandID || "", commandID: request.commandID || request.id || "", requestID: request.requestID || "",
      promptHash: request.promptHash || "", operation: request.operation || "", tabURL: location.href,
      sessionID: window.name || "", provider: request.provider || active?.provider || "deepSeekWeb",
      modelLabel: document.querySelector('button[aria-label*="打开模式选择器"]')?.getAttribute("aria-label") || null, ...value };
  }
  function send(request, value) {
    const payload = response(request, value);
    if (typeof safari !== "undefined" && safari.extension && safari.extension.dispatchMessage)
      safari.extension.dispatchMessage(RESPONSE_NAME, payload);
    return payload;
  }
  function textarea() {
    const config = currentConfig();
    if (!config) return null;
    return [...document.querySelectorAll(config.composer)].find(e => visible(e) && (config.label === "Gemini"
      ? geminiComposerLabel(e)
      : /给\s*DeepSeek\s*发送消息|Message\s+DeepSeek/i.test(e.getAttribute("placeholder") || "")));
  }
  function messages() {
    const config = currentConfig();
    if (!config) return [];
    const ordered = [...document.querySelectorAll(config.message || (config.user + "," + config.assistant))];
    if (ordered.length) return ordered;
    const result = [...document.querySelectorAll(config.user), ...document.querySelectorAll(config.assistant)];
    return [...new Set(result)];
  }
  function markerFor(request) {
    return "【剧本工作室请求:" + request.requestID + ";内容:" + request.promptHash + "】";
  }
  function userMessage(marker) {
    const config = currentConfig();
    return config && [...document.querySelectorAll(config.user)].find(e =>
      !e.querySelector(config.answer) && e.textContent.includes(marker));
  }
  function validRequest(request) {
    return /^[0-9a-f-]{36}$/i.test(request.requestID || "") && /^[0-9a-f]{64}$/i.test(request.promptHash || "");
  }
  function control() {
    const t = textarea();
    if (!t) return null;
    if (currentConfig().label === "Gemini")
      return document.querySelector('button[aria-label="发送"], button[aria-label="Send"]');
    const candidates = t.parentElement?.parentElement?.querySelectorAll(".ds-button--primary.ds-button--circle");
    return candidates?.length === 1 ? candidates[0] : null;
  }
  function composerValue(element) { return currentConfig().label === "Gemini" ? (element.textContent || "") : (element.value || ""); }
  function setComposer(element, value) {
    if (currentConfig().label === "Gemini") {
      element.textContent = value;
      if (typeof InputEvent === "function") element.dispatchEvent(new InputEvent("input", {bubbles:true, inputType:"insertText", data:value}));
      else element.dispatchEvent(new Event("input", {bubbles:true}));
    } else {
      Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,"value").set.call(element, value);
      element.dispatchEvent(new Event("input",{bubbles:true}));
    }
  }
  function smartSearchControl() {
    return [...document.querySelectorAll('.ds-toggle-button[aria-pressed]')].find(e =>
      /^(智能搜索|智能搜尋|Smart Search|Search)$/i.test((e.textContent || "").trim()));
  }
  function ensureSearchDisabled(request, allowClick) {
    if (!request.disableSearch || currentConfig().label !== "DeepSeek") return null;
    const toggle = smartSearchControl();
    if (!toggle) return {ok:false, errorCode:"search_control_unavailable", error:"无法确认智能搜索开关，已暂停发送。"};
    if (toggle.getAttribute("aria-pressed") === "false") return null;
    if (allowClick && toggle.getAttribute("aria-pressed") === "true" && Date.now() - searchDisableRequestedAt > 1000) {
      searchDisableRequestedAt = Date.now();
      toggle.click();
    }
    return {ok:true, status:"configuring", composerObserved:true};
  }
  function bound(request) {
    const marker = markerFor(request);
    return window.name === "StoryMentor:" + request.requestID || !!userMessage(marker);
  }
  function stopObserver() {
    if (observer) observer.disconnect();
    observer = null;
    if (stableTimer !== null) { clearTimeout(stableTimer); stableTimer = null; }
  }
  function finalAssistant(request) {
    const config = currentConfig();
    const marker = markerFor(request), user = userMessage(marker);
    if (!user) return null;
    const all = messages(), index = all.indexOf(user), following = all.slice(index + 1);
    const assistant = following.find(e => e.querySelector(config.answer));
    if (!assistant) return null;
    if (following.slice(0, following.indexOf(assistant)).some(e => e.matches(config.user))) return null;
    const answer = assistant.querySelector(config.answer);
    let text = (answer.innerText || answer.textContent || "").trim();
    const code = typeof answer.querySelectorAll === "function" ? [...answer.querySelectorAll("code")] : [];
    if (code.length === 1) {
      const raw = (code[0].innerText || code[0].textContent || "").trim();
      const outside = text.replace(raw, "");
      if (raw && /^(?:\s|json|复制代码|copy code)*$/i.test(outside)) {
        try { const value = JSON.parse(raw); if (value && typeof value === "object") text = raw; } catch (_) {}
      }
    }
    const completed = config.label === "Gemini"
      ? assistant.querySelector('button[aria-label="复制"], button[aria-label="Copy"], button[aria-label="重做"], button[aria-label="Redo"]')
      : assistant.parentElement?.querySelector('[role="button"][aria-label="朗读"], [role="button"][aria-label="Read aloud"]');
    return { assistant, text, completed: !!completed };
  }
  function observe(request) {
    stopObserver();
    if (typeof MutationObserver === "undefined" || !document.body) return;
    observer = new MutationObserver(() => {
      emitProgress(request);
      if (stableTimer !== null) clearTimeout(stableTimer);
      stableTimer = setTimeout(() => { stableTimer = null; emitProgress(request); }, 1500);
    });
    observer.observe(document.body, {subtree: true, childList: true, characterData: true});
  }
  function emitProgress(request) {
    if (stopped || !active || active.requestID !== request.requestID || active.promptHash !== request.promptHash || !bound(request)) return;
    const result = finalAssistant(request);
    if (!result) return;
    const now = Date.now(), key = result.text;
    if (!active.lastAnswer || active.lastAnswer.key !== key) active.lastAnswer = {key, at: now};
    const stable = now - active.lastAnswer.at >= 1500;
    const status = result.text && result.completed && stable ? "completed" : "running";
    if (active.lastSent === key + "|" + status) return;
    active.lastSent = key + "|" + status;
    send(request, {ok: true, type: status === "completed" ? "completed" : "progress",
      status, requestID: request.requestID, promptHash: request.promptHash,
      response: result.text || null});
    if (status === "completed") { active.completed = true; stopObserver(); }
  }

  function handle(request) {
    request = request || {};
    const provider = request.provider || "deepSeekWeb", config = providerConfig(provider);
    window.__storyMentorProvider = provider;
    if (!config) return send(request, {ok:false, errorCode:"invalid_provider", error:"未知网页提供方。"});
    if (location.origin !== config.origin) return send(request, {ok:false, errorCode:"wrong_site", error:"当前页面与任务提供方不匹配。"});
    if (request.operation === "probe") return send(request, {ok:true, composerObserved:!!textarea()});
    if (request.operation === "canReset") {
      const t = textarea();
      if (t && composerValue(t).trim()) return send(request, {ok:false,errorCode:"occupied",error:"当前页面还有未发送文字，请先处理后再开启新对话。"});
      return send(request, {ok:true,status:"resettable"});
    }
    if (!validRequest(request)) return send(request, {ok:false, errorCode:"invalid_request", error:"任务标识无效。"});
    const name = "StoryMentor:" + request.requestID, marker = markerFor(request);
    if (request.operation === "resetSession") {
      if (!textarea()) return send(request, {ok:false,errorCode:"login_required",error:"请完成网页登录后再开启新对话。"});
      if (messages().length || composerValue(textarea()).trim())
        return send(request, {ok:false,errorCode:"occupied",error:"当前页面不是空白新对话，未替换内容。"});
      stopObserver(); active = null; stopped = false;
      window.name = ""; window.__storyMentorPrepared = null; window.__storyMentorSent = null;
      return send(request, {ok:true,status:"reset"});
    }
    if (request.operation === "prepare") {
      if (!textarea()) return send(request, {ok:false, errorCode:"login_required", error:"请在 " + config.label + " 网页中完成登录或验证。"});
      const search = ensureSearchDisabled(request, true);
      if (search) return send(request, search);
      if (window.name !== name) {
        if (window.name.startsWith("StoryMentor:") || messages().length || composerValue(textarea()))
          return send(request, {ok:false, errorCode:"occupied", error:"页面含有其他对话或未发送文字，未替换。"});
        window.name = name;
      }
      active = {requestID: request.requestID, promptHash: request.promptHash, provider, commandID: request.commandID || request.id || ""}; stopped = false;
      return send(request, {ok:true, status:userMessage(marker) ? "submitted" : "prepared", composerObserved:true});
    }
    if (request.operation === "stop" || request.operation === "resume" || request.operation === "heartbeat") {
      if (!bound(request)) return send(request, {ok:false, errorCode:"wrong_session", error:"无法核对原任务对话，未改变任务状态。"});
      active = {requestID: request.requestID, promptHash: request.promptHash, provider, commandID: request.commandID || request.id || ""};
      if (request.operation === "stop") { stopped = true; return send(request, {ok:true, status:"paused"}); }
      if (request.operation === "resume") { stopped = false; observe(request); return send(request, {ok:true, status:"resumed"}); }
      return send(request, {ok:true, status:stopped ? "paused" : "alive", bound:true});
    }
    if (!bound(request)) return send(request, {ok:false, errorCode:"wrong_session", error:"无法核对原任务对话，未发送新请求。"});
    window.name = name;
    if (!active || active.requestID !== request.requestID || active.promptHash !== request.promptHash)
      active = {requestID: request.requestID, promptHash: request.promptHash, provider, commandID: request.commandID || request.id || ""};
    if (request.operation === "release") {
      const result = finalAssistant(request);
      const users = messages().filter(e => !e.querySelector(config.answer));
      if (!result?.completed || !result.text || users.length !== 1 || (textarea() && composerValue(textarea())))
        return send(request, {ok:false,errorCode:"occupied",error:"页面有后续内容，保留标签页。"});
      stopObserver(); active.completed = true;
      return send(request, {ok:true,status:"releasable"});
    }
    if (request.operation === "fill") {
      if (userMessage(marker)) return send(request, {ok:true,status:"submitted"});
      if (window.__storyMentorSent === marker) return send(request, {ok:true,status:"submitting"});
      const t = textarea();
      if (!t) return send(request, {ok:false,errorCode:"login_required",error:config.label + " 登录或页面状态已变化。"});
      const prompt = marker + "\n此标识仅供本地任务核对，不要复制进回答。\n\n" + request.prompt;
      if (messages().length || (composerValue(t) && composerValue(t) !== prompt)) return send(request, {ok:false,errorCode:"occupied",error:"专用页被编辑过，未覆盖或发送。"});
      setComposer(t, prompt);
      window.__storyMentorPrepared = marker;
      return send(request, {ok:true,status:"prepared"});
    }
    if (request.operation === "send") {
      if (userMessage(marker) || window.__storyMentorSent === marker) return send(request, {ok:true,status:"submitted"});
      const search = ensureSearchDisabled(request, false);
      if (search) return send(request, {ok:false,errorCode:"search_control_unavailable",error:"智能搜索尚未关闭，已暂停发送。"});
      const t = textarea(), button = control();
      if (!t || window.__storyMentorPrepared !== marker || !composerValue(t).startsWith(marker)) return send(request, {ok:false,errorCode:"not_prepared",error:"页面中的待发送内容与任务不符。"});
      if (!button || button.classList.contains("ds-button--disabled") || button.getAttribute("aria-disabled") === "true") return send(request, {ok:false,errorCode:"submit_unavailable",error:"发送控件尚未就绪，请保留任务并检查 Safari。"});
      window.__storyMentorSent = marker; button.click(); observe(request);
      return send(request, {ok:true,status:"submitted"});
    }
    if (request.operation === "poll") {
      if (stopped) return send(request, {ok:true,status:"paused"});
      if (!observer && !active.completed) observe(request);
      const result = finalAssistant(request);
      if (!result) return send(request, {ok:true,status:"waiting"});
      const now = Date.now();
      if (!active.lastAnswer || active.lastAnswer.key !== result.text) active.lastAnswer = {key:result.text,at:now};
      const stable = now - active.lastAnswer.at >= 1500;
      const status = result.text && result.completed && stable ? "completed" : "running";
      if (status === "completed") { active.completed = true; stopObserver(); }
      return send(request, {ok:true,status,response:result.text || null});
    }
    return send(request, {ok:false,errorCode:"invalid_operation",error:"未知网页任务操作。"});
  }

  function topLevelPage() {
    try { return window.top === window; } catch (_) { return false; }
  }
  function sendHelloAndStartHeartbeat() {
    const provider = location.origin === "https://gemini.google.com" ? "geminiSafari"
      : (location.origin === VALID_ORIGIN ? "deepSeekWeb" : null);
    if (!provider || !topLevelPage()) return;
    window.__storyMentorProvider = provider;
    if (typeof safari !== "undefined" && safari.extension && safari.extension.dispatchMessage) {
      safari.extension.dispatchMessage(HELLO_NAME, {pageID: PAGE_ID, provider, tabURL: location.href, sessionID: window.name || "", composerObserved: !!textarea()});
      if (typeof setInterval === "function") {
        heartbeatTimer = setInterval(() => {
          if (!active) {
            // Keep discovery alive while Safari finishes loading the app or
            // restoring login state. The handler deduplicates by pageID.
            safari.extension.dispatchMessage(HELLO_NAME,
              {pageID: PAGE_ID, provider, tabURL: location.href, sessionID: window.name || "", composerObserved: !!textarea()});
            return;
          }
          const activeConfig = providerConfig(active?.provider);
          if (active.completed || !activeConfig || location.origin !== activeConfig.origin || !topLevelPage() || !bound(active)) return;
          safari.extension.dispatchMessage(HEARTBEAT_NAME, {pageID: PAGE_ID, ok:true, type:"heartbeat", operation:"heartbeat", provider: active.provider, tabURL: location.href, sessionID: window.name || "",
            requestID: active.requestID, promptHash: active.promptHash, status: stopped ? "paused" : "alive"});
        }, 2000);
      }
    }
  }
  if (typeof safari !== "undefined" && safari.self && safari.self.addEventListener)
    safari.self.addEventListener("message", event => {
      if (event.name !== REQUEST_NAME) return;
      handle(event.message || {});
    });
  sendHelloAndStartHeartbeat();
  if (typeof window !== "undefined") window.StoryMentorDeepSeekContent = {handle, emitProgress};
})();
