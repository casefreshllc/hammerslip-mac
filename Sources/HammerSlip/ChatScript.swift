import Foundation

/// The script HammerSlip adds to Whatnot's live show page inside the chat window.
///
///  * Shows only the chat: everything else on the page is hidden, and the chat panel fills the
///    window. Whatnot marks its chat with fixed test names (desktop-chat-panel, chat-message,
///    chat-input), which stay the same when the page is restyled.
///  * Mutes and pauses the stream's video, so its sound doesn't echo your show.
///  * Adds a badge next to buyers' names (what they bought this show, or "waiting for payment"),
///    and highlights messages that @mention you.
///  * Right-clicking a message asks the app for its menu (print a label, reply, copy name).
///  * Messages are typed in HammerSlip's own box and handed to Whatnot's chat box (send), so a
///    pop-up on the page can never stop you typing. Whatnot's own box is hidden.
///  * Pop-ups Whatnot opens (sign-in prompts, notices) are shown inside the chat window, so
///    they can be seen and closed instead of silently blocking the page.
enum ChatScript {
    static let source = #"""
    (() => {
      if (window.__hs) return;
      const hs = window.__hs = { buyers: {}, seller: "", badges: true, mentions: true, version: 0, on: null };
      const post = (m) => { try { window.webkit.messageHandlers.hammerslip.postMessage(m); } catch (e) {} };
      const css = `
        html.hs-chat, html.hs-chat body { overflow: hidden !important; }
        html.hs-chat body * { visibility: hidden !important; }
        html.hs-chat [data-testid="desktop-chat-panel"], html.hs-chat [data-testid="desktop-chat-panel"] * { visibility: visible !important; }
        html.hs-chat [data-testid="desktop-chat-panel"] {
          position: fixed !important; left: 0 !important; top: 0 !important; right: auto !important; bottom: auto !important;
          width: var(--hs-w, 380px) !important; max-width: none !important; height: 100vh !important;
          z-index: 2147483647 !important; background: #fff; transform: none !important; }
        .hs-badge { display: inline-block; margin-left: 6px; padding: 0 6px; border-radius: 6px; font-size: 11px;
          font-weight: 600; line-height: 16px; vertical-align: middle; white-space: nowrap; }
        .hs-buy { background: #dff3e4; color: #1e6b34; }
        .hs-wait { background: #fdf0d5; color: #8a5a00; }
        .hs-mention { background: rgba(255, 178, 31, 0.18) !important; box-shadow: inset 3px 0 0 #f3a712 !important; }
        html.hs-chat body, html.hs-chat [data-testid="desktop-chat-panel"] { pointer-events: auto !important; }
        html.hs-chat .hs-hidden { display: none !important; }
        html.hs-chat [role="dialog"], html.hs-chat [role="alertdialog"], html.hs-chat [aria-modal="true"], html.hs-chat [data-testid="dialog-content"], html.hs-chat [role="dialog"] *, html.hs-chat [role="alertdialog"] *, html.hs-chat [aria-modal="true"] *, html.hs-chat [data-testid="dialog-content"] * {
          visibility: visible !important; pointer-events: auto !important; }
        html.hs-chat [role="dialog"], html.hs-chat [role="alertdialog"], html.hs-chat [aria-modal="true"], html.hs-chat [data-testid="dialog-content"] {
          position: fixed !important; left: 8px !important; top: 8px !important; right: auto !important; bottom: auto !important;
          width: calc(var(--hs-w, 380px) - 16px) !important; max-width: none !important; max-height: calc(100vh - 16px) !important;
          overflow: auto !important; transform: none !important; margin: 0 !important; z-index: 2147483647 !important;
          background: #fff; border-radius: 12px; box-shadow: 0 6px 24px rgba(0,0,0,0.25); }
      `;
      const addStyle = () => {
        if (document.getElementById("hs-style")) return;
        const s = document.createElement("style");
        s.id = "hs-style";
        s.textContent = css;
        (document.head || document.documentElement).appendChild(s);
      };
      // Whatnot's pop-ups block scrolling everywhere else on the page while they're open. Scrolling
      // inside the chat always goes through: the chat's scroll events are kept away from that.
      const inChat = (t) => !!(t && t.closest && t.closest('[data-testid="desktop-chat-panel"]'));
      for (const type of ["wheel", "mousewheel", "touchmove"]) {
        window.addEventListener(type, (e) => {
          if (document.documentElement.classList.contains("hs-chat") && inChat(e.target)) e.stopPropagation();
        }, { capture: true, passive: true });
      }

      // Close whatever Whatnot pop-up is open (as pressing Esc would).
      hs.closePopups = () => {
        const opts = { key: "Escape", code: "Escape", keyCode: 27, which: 27, bubbles: true, cancelable: true };
        const targets = [document.activeElement, ...document.querySelectorAll('[role="dialog"], [aria-modal="true"], [data-testid="dialog-content"]'), document];
        for (const t of targets) { if (t) t.dispatchEvent(new KeyboardEvent("keydown", opts)); }
        return document.querySelectorAll('[role="dialog"], [aria-modal="true"], [data-testid="dialog-content"]').length;
      };

      hs.setWidth = (w) => { document.documentElement.style.setProperty("--hs-w", w + "px"); };
      hs.setOptions = (o) => { Object.assign(hs, o); hs.version++; tick(); };

      const firstText = (msg) => {
        const w = document.createTreeWalker(msg, NodeFilter.SHOW_TEXT, { acceptNode: (n) => {
          const p = n.parentElement;
          if (!p || p.closest("[data-hs]") || p.closest('[data-testid="chat-message-avatar-link"]')) return NodeFilter.FILTER_REJECT;
          return n.nodeValue.trim() ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
        }});
        return w.nextNode();
      };

      const decorate = (msg) => {
        const sig = hs.version + "|" + (msg.innerText || "").slice(0, 300);
        if (msg.dataset.hsSig === sig) return;
        msg.querySelectorAll("[data-hs]").forEach((e) => e.remove());
        msg.classList.remove("hs-mention");
        const t = firstText(msg);
        if (!t) return;
        const user = t.nodeValue.trim().replace(/^@/, "");
        msg.dataset.hsUser = user;
        const b = hs.buyers[user.toLowerCase()];
        if (hs.badges && b && t.parentElement) {
          const s = document.createElement("span");
          s.dataset.hs = "1";
          s.className = "hs-badge " + (b.waiting ? "hs-wait" : "hs-buy");
          s.textContent = b.label;
          t.parentElement.after(s);
        }
        const text = (msg.innerText || "").toLowerCase();
        if (hs.mentions && hs.seller && text.includes("@" + hs.seller.toLowerCase())) msg.classList.add("hs-mention");
        msg.dataset.hsSig = hs.version + "|" + (msg.innerText || "").slice(0, 300);
      };

      const tick = () => {
        addStyle();
        const panel = document.querySelector('[data-testid="desktop-chat-panel"]');
        const on = !!panel && /\/live\//.test(location.pathname);
        document.documentElement.classList.toggle("hs-chat", on);
        if (on !== hs.on) { hs.on = on; post({ type: "state", chat: on, path: location.pathname }); }
        document.querySelectorAll("video, audio").forEach((v) => {
          v.muted = true;
          if (!v.paused) { try { v.pause(); } catch (e) {} }
        });
        if (panel) panel.querySelectorAll('[data-testid="chat-message"]').forEach(decorate);
        const input = document.querySelector('[data-testid="chat-input"]');
        const row = input && (input.closest("form") || input.parentElement);
        if (row && !row.classList.contains("hs-hidden")) row.classList.add("hs-hidden");
        const hasInput = !!input;
        if (hasInput !== hs.hasInput) { hs.hasInput = hasInput; post({ type: "input", available: hasInput }); }
      };

      const setValue = (i, text) => {
        const proto = i.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(proto, "value").set.call(i, text);
        i.dispatchEvent(new Event("input", { bubbles: true }));
      };
      const wait = (ms) => new Promise((r) => setTimeout(r, ms));
      const cleared = async (i) => { for (let k = 0; k < 12; k++) { await wait(100); if (!i.value.trim()) return true; } return false; };

      // Send a chat message through Whatnot's own chat box: "sent", "no-input" or "not-sent".
      hs.send = async (text) => {
        const i = document.querySelector('[data-testid="chat-input"]');
        if (!i) return "no-input";
        if (i.disabled || i.readOnly) return "not-sent";
        setValue(i, text);
        await wait(60);
        const f = i.closest("form");
        if (f && f.requestSubmit) { f.requestSubmit(); if (await cleared(i)) return "sent"; }
        const key = { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true };
        i.dispatchEvent(new KeyboardEvent("keydown", key));
        i.dispatchEvent(new KeyboardEvent("keypress", key));
        i.dispatchEvent(new KeyboardEvent("keyup", key));
        if (await cleared(i)) return "sent";
        const btn = f && f.querySelector('button[type="submit"], button:not([type])');
        if (btn) { btn.click(); if (await cleared(i)) return "sent"; }
        return "not-sent";
      };

      document.addEventListener("contextmenu", (e) => {
        const m = e.target && e.target.closest && e.target.closest('[data-testid="chat-message"]');
        if (!m || !m.dataset.hsUser) return;
        e.preventDefault();
        post({ type: "menu", user: m.dataset.hsUser });
      }, true);

      let queued = false;
      const schedule = () => {
        if (queued) return;
        queued = true;
        requestAnimationFrame(() => { queued = false; tick(); });
      };
      new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
      setInterval(tick, 1000);
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", tick); else tick();
    })();
    """#
}
