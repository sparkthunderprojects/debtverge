/* DeskVerge live chat. Add to any site:
   <script src="https://app.debtverge.com/deskverge-chat.js" data-key="YOUR_KEY" async></script> */
(function () {
  var s = document.currentScript;
  var key = s && s.getAttribute("data-key");
  if (!key || !/^[a-f0-9]{32}$/.test(key) || window.__deskvergeChat) return;
  window.__deskvergeChat = true;
  var API = "https://vcbtrphkavngjomeozek.supabase.co/functions/v1/desk-portal";
  var STORE = "deskverge-chat-" + key;
  function call(body) {
    return fetch(API, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) })
      .then(function (r) { return r.json().then(function (j) { if (!r.ok) throw new Error(j.error || "Something went wrong"); return j; }); });
  }
  var saved = null;
  try { saved = localStorage.getItem(STORE); } catch (e) {}
  call({ action: "chat_config", key: key }).then(function (cfg) { build(cfg); }).catch(function () {});

  function el(tag, css, text) { var e = document.createElement(tag); if (css) e.style.cssText = css; if (text != null) e.textContent = text; return e; }

  function build(cfg) {
    var color = /^#[0-9a-fA-F]{6}$/.test(cfg.color) ? cfg.color : "#0f766e";
    var host = el("div", "position:fixed;right:20px;bottom:20px;z-index:2147483000;font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif");
    var root = host.attachShadow({ mode: "open" });
    var token = saved, open = false, timer = null, seen = 0;

    var btn = el("button", "width:56px;height:56px;border-radius:50%;border:0;background:" + color + ";color:#fff;cursor:pointer;box-shadow:0 6px 20px rgba(0,0,0,.25);font-size:24px", "\u{1F4AC}");
    btn.setAttribute("aria-label", "Chat with " + cfg.brand);
    var panel = el("div", "display:none;position:absolute;right:0;bottom:70px;width:340px;max-width:calc(100vw - 40px);height:460px;max-height:calc(100vh - 110px);background:#fff;border-radius:14px;box-shadow:0 12px 40px rgba(0,0,0,.28);overflow:hidden;flex-direction:column");
    var head = el("div", "background:" + color + ";color:#fff;padding:14px 16px;font-weight:600;font-size:15px", cfg.brand);
    var log = el("div", "flex:1;overflow-y:auto;padding:12px;background:#f8fafc;font-size:14px");
    var form = el("form", "display:flex;gap:8px;padding:10px;border-top:1px solid #e2e8f0;background:#fff");
    var input = el("input", "flex:1;border:1px solid #cbd5e1;border-radius:8px;padding:9px 10px;font-size:14px;min-width:0");
    input.placeholder = "Type your message"; input.maxLength = 4000; input.setAttribute("aria-label", "Message");
    var send = el("button", "border:0;background:" + color + ";color:#fff;border-radius:8px;padding:0 14px;font-size:14px;cursor:pointer", "Send");
    var note = el("p", "margin:0;padding:4px 12px;color:#be123c;font-size:13px;background:#fff;display:none");
    function say(t) { note.textContent = t; note.style.display = t ? "block" : "none"; }
    var clip = el("button", "border:1px solid #cbd5e1;background:#fff;color:#475569;border-radius:8px;padding:0 10px;font-size:16px;cursor:pointer", "\u{1F4CE}");
    clip.type = "button"; clip.setAttribute("aria-label", "Attach a file"); clip.title = "Attach a file (up to 5 MB)";
    var pick = el("input"); pick.type = "file"; pick.style.display = "none";
    pick.accept = ".png,.jpg,.jpeg,.gif,.webp,.pdf,.txt,.csv,.zip,.doc,.docx,.xls,.xlsx";
    clip.addEventListener("click", function () {
      if (!token) { say("Send your first message, then you can attach a file."); return; }
      pick.click();
    });
    pick.addEventListener("change", function () {
      var f = pick.files && pick.files[0]; pick.value = ""; if (!f) return;
      say("Sending file\u2026"); clip.disabled = true;
      var fd = new FormData(); fd.append("token", token); fd.append("file", f);
      fetch(API.replace("desk-portal", "desk-upload"), { method: "POST", body: fd })
        .then(function (r) { return r.json().catch(function () { return {}; }).then(function (j) { if (!r.ok) throw new Error(j.error || "The file could not be sent"); say(""); poll(); }); })
        .catch(function (x) { say(x.message); })
        .then(function () { clip.disabled = false; });
    });
    form.appendChild(clip); form.appendChild(input); form.appendChild(send);
    var intro = el("div", "flex:1;padding:14px;display:flex;flex-direction:column;gap:8px;background:#fff");
    var hello = el("p", "margin:0;color:#334155;font-size:14px;line-height:1.5", cfg.welcome);
    var nm = el("input", "border:1px solid #cbd5e1;border-radius:8px;padding:9px 10px;font-size:14px"); nm.placeholder = "Your name"; nm.maxLength = 120; nm.setAttribute("aria-label", "Your name");
    var em = el("input", "border:1px solid #cbd5e1;border-radius:8px;padding:9px 10px;font-size:14px"); em.placeholder = "Email (optional)"; em.type = "email"; em.setAttribute("aria-label", "Email, optional");
    var trap = el("input", "position:absolute;left:-9999px"); trap.tabIndex = -1; trap.setAttribute("aria-hidden", "true"); trap.autocomplete = "off";
    var err = el("p", "margin:0;color:#be123c;font-size:13px");
    intro.appendChild(hello); intro.appendChild(nm); intro.appendChild(em); intro.appendChild(trap); intro.appendChild(err);
    panel.appendChild(head); panel.appendChild(log); panel.appendChild(note); panel.appendChild(form);
    root.appendChild(panel); root.appendChild(btn);

    function bubble(m) {
      var mine = m.who === "you";
      var b = el("div", "max-width:85%;margin:0 0 8px " + (mine ? "auto" : "0") + ";padding:8px 11px;border-radius:12px;line-height:1.45;white-space:pre-wrap;word-break:break-word;" +
        (mine ? "background:" + color + ";color:#fff" : "background:#fff;color:#0f172a;box-shadow:0 1px 2px rgba(0,0,0,.1)"), m.body);
      log.appendChild(b);
    }
    function render(msgs) {
      if (msgs.length === seen) return;
      log.textContent = ""; msgs.forEach(bubble); seen = msgs.length; log.scrollTop = log.scrollHeight;
    }
    function poll() {
      if (!token) return;
      call({ action: "ticket", token: token }).then(function (t) { render(t.messages || []); }).catch(function () {});
    }
    function startTimer() { if (!timer) timer = setInterval(function () { if (open) poll(); }, 5000); }
    function showChat() {
      if (intro.parentNode) intro.parentNode.removeChild(intro);
      log.style.display = ""; form.style.display = "flex"; poll(); startTimer();
    }
    function showIntro() { log.style.display = "none"; form.style.display = "flex"; panel.insertBefore(intro, form); }

    form.addEventListener("submit", function (e) {
      e.preventDefault();
      var text = input.value.trim(); if (!text) return;
      err.textContent = ""; send.disabled = true;
      var p;
      if (token) p = call({ action: "reply", token: token, message: text }).then(function () {});
      else {
        if (!nm.value.trim()) { err.textContent = "Please tell us your name."; send.disabled = false; return; }
        p = call({ action: "chat_start", key: key, name: nm.value, email: em.value, message: text, website: trap.value }).then(function (r) {
          token = r.token; try { localStorage.setItem(STORE, token); } catch (x) {}
          showChat();
        });
      }
      p.then(function () { input.value = ""; poll(); }).catch(function (x) { err.textContent = x.message; }).then(function () { send.disabled = false; });
    });
    btn.addEventListener("click", function () {
      open = !open; panel.style.display = open ? "flex" : "none";
      if (open) { if (token) showChat(); else showIntro(); input.focus(); }
    });
    document.body.appendChild(host);
  }
})();
