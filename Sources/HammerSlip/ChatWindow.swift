import AppKit
import HammerSlipCore
import SwiftUI
import WebKit

/// The live show HammerSlip's Whatnot connection reports.
struct LiveShow: Equatable {
    let id: String
    let title: String
}

/// What a buyer has done this session (for the badges in the chat).
struct BuyerStat {
    var count = 0
    var total = 0.0
    var waiting = false

    var label: String {
        if count == 0 { return "waiting for payment" }
        var s = "bought \(count)"
        if total > 0 { s += " · $\(Int(total.rounded()))" }
        if waiting { s += " · waiting" }
        return s
    }
}

/// Passes script messages on without the web view keeping the controller alive.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// The pop-out chat: Whatnot's own live show page in a web view, showing only its chat.
/// You sign in to Whatnot in it once (it remembers you), and can chat as usual.
final class ChatController: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    static weak var current: ChatController?
    static let liveBase = "https://www.whatnot.com/live/"
    // Whatnot serves its full website to Safari; the web view says it's Safari so the chat looks the same.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    let webView: WKWebView
    weak var model: AppModel?
    weak var host: ChatHostView?
    weak var window: NSWindow? { didSet { applyOnTop() } }

    @Published var showID: String?
    @Published var showTitle = ""
    @Published var hasPage = false
    @Published var chatShowing = false
    @Published var inputAvailable = false       // Whatnot's chat box is on the page
    @Published var draft = ""                   // HammerSlip's message box
    @Published var sending = false
    @Published var sendProblem = ""
    @Published var focusRequest = 0
    private var cssWidth = 0
    private var urlObservation: NSKeyValueObservation?
    private var attached = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()                    // stays signed in
        config.mediaTypesRequiringUserActionForPlayback = .all  // no stream sound
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: ChatScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = ucc
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = ChatController.userAgent
        webView.allowsBackForwardNavigationGestures = true
        super.init()
        ucc.add(WeakScriptHandler(self), name: "hammerslip")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        urlObservation = webView.observe(\.url) { [weak self] _, _ in
            DispatchQueue.main.async { self?.host?.needsLayout = true }
        }
        ChatController.current = self
    }

    /// True while a live show page is open: it's laid out at full desktop width (so Whatnot shows
    /// its desktop chat), and only the left part, where the chat is moved to, is visible.
    var onShowPage: Bool { webView.url?.path.contains("/live/") ?? false }

    func attach(_ m: AppModel) {
        model = m
        if attached { return }
        attached = true
        if m.selfTesting {
            loadSelfTestPage()
        } else if let s = m.liveShow {
            open(s)
        }
    }

    func open(_ show: LiveShow) {
        showID = show.id
        showTitle = show.title
        hasPage = true
        if let url = URL(string: ChatController.liveBase + show.id) { webView.load(URLRequest(url: url)) }
    }

    /// A show link (or its ID) pasted in by hand.
    @discardableResult
    func openLink(_ text: String) -> Bool {
        let re = try? NSRegularExpression(pattern: "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
        let ns = text as NSString
        guard let m = re?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return false }
        open(LiveShow(id: ns.substring(with: m.range).lowercased(), title: "Whatnot show"))
        return true
    }

    /// Your show went live (or changed): switch the chat to it.
    func liveShowChanged(_ show: LiveShow?) {
        guard let s = show else { return }
        if s.id != showID {
            open(s)
        } else {
            showTitle = s.title
        }
    }

    func signIn() {
        hasPage = true
        webView.load(URLRequest(url: URL(string: "https://www.whatnot.com/login")!))
    }

    func backToChat() {
        if let id = showID { open(LiveShow(id: id, title: showTitle)) } else { hasPage = false }
    }

    func closePopups() {
        webView.evaluateJavaScript("window.__hs && window.__hs.closePopups()", completionHandler: nil)
    }

    func reload() {
        if hasPage { webView.reload() }
    }

    func openInBrowser() {
        let url = showID.flatMap { URL(string: ChatController.liveBase + $0) } ?? webView.url
        if let u = url { NSWorkspace.shared.open(u) }
    }

    func applyOnTop() {
        guard let w = window, let m = model else { return }
        let on = m.cfg.chatOnTop
        w.level = on ? .floating : .normal
        if on {
            w.collectionBehavior.insert(.canJoinAllSpaces)
            w.collectionBehavior.insert(.fullScreenAuxiliary)
        } else {
            w.collectionBehavior.remove(.canJoinAllSpaces)
            w.collectionBehavior.remove(.fullScreenAuxiliary)
        }
    }

    // MARK: talking to the page

    func pushWidth(_ w: CGFloat) {
        let px = Int(w.rounded())
        if px == cssWidth { return }
        cssWidth = px
        webView.evaluateJavaScript("window.__hs && window.__hs.setWidth(\(px))", completionHandler: nil)
    }

    /// Buyers, your username and the badge/mention settings, for the page.
    func pushOptions() {
        guard let m = model else { return }
        var buyers: [String: Any] = [:]
        for (name, s) in m.buyerStats { buyers[name] = ["label": s.label, "waiting": s.count == 0] }
        let opts: [String: Any] = ["buyers": buyers, "seller": m.sellerUsername ?? "",
                                   "badges": m.cfg.chatBadges, "mentions": m.cfg.chatMentions]
        guard let d = try? JSONSerialization.data(withJSONObject: opts), let js = String(data: d, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.__hs && window.__hs.setOptions(\(js))", completionHandler: nil)
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        switch body["type"] as? String {
        case "state":
            chatShowing = (body["chat"] as? Bool) ?? false
            let w = cssWidth
            cssWidth = 0
            pushWidth(CGFloat(w > 0 ? w : 380))
            pushOptions()
        case "input":
            inputAvailable = (body["available"] as? Bool) ?? false
        case "menu":
            if let user = body["user"] as? String { showMenu(for: user) }
        default:
            break
        }
    }

    // MARK: right-click menu on a chat message

    private func showMenu(for user: String) {
        let menu = NSMenu()
        for (title, action) in [("Print label for @\(user)", #selector(printLabel(_:))),
                                ("Reply to @\(user)", #selector(reply(_:))),
                                ("Copy username", #selector(copyName(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = user
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func printLabel(_ sender: NSMenuItem) {
        guard let user = sender.representedObject as? String else { return }
        model?.manualPrint(user)
    }

    @objc private func reply(_ sender: NSMenuItem) {
        guard let user = sender.representedObject as? String else { return }
        replyTo(user)
    }

    func replyTo(_ user: String) {
        let mention = "@\(user) "
        draft = draft.hasPrefix(mention) ? draft : mention + draft
        focusRequest += 1
    }

    /// Hands the message to Whatnot's chat box and presses send.
    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || sending { return }
        sending = true
        sendProblem = ""
        webView.callAsyncJavaScript("return window.__hs ? await window.__hs.send(text) : 'no-input'",
                                    arguments: ["text": text], in: nil, in: .page) { [weak self] result in
            guard let self = self else { return }
            self.sending = false
            let r: String
            switch result {
            case .success(let v): r = (v as? String) ?? "not-sent"
            case .failure: r = "not-sent"
            }
            switch r {
            case "sent":
                self.draft = ""
            case "no-input":
                self.sendProblem = "Whatnot isn't showing a chat box. Sign in to Whatnot (⋯ menu) to chat."
            default:
                self.sendProblem = "The message didn't send. Check for a Whatnot message above, or sign in (⋯ menu)."
            }
            self.focusRequest += 1
        }
    }

    @objc private func copyName(_ sender: NSMenuItem) {
        guard let user = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(user, forType: .string)
    }

    // MARK: web view

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let w = cssWidth
        cssWidth = 0
        pushWidth(CGFloat(w > 0 ? w : 380))
        pushOptions()
        host?.needsLayout = true
    }

    /// Links that open a new window (e.g. sign-in) open in the chat window itself.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    // MARK: self-test (automated build only)

    static let selfTestPage = """
    <!doctype html><html><body style="margin:0;font-family:-apple-system,sans-serif">
    <div style="display:flex"><div style="width:900px;height:700px;background:#222;color:#fff">video</div>
    <div data-testid="desktop-chat-panel" style="width:287px"><div id="chat">
    <div data-testid="virtuoso-item-list"></div>
    <form onsubmit="event.preventDefault(); const i = this.querySelector('input'); if (i.value.trim()) { add('honeydab3d', i.value); i.value = ''; }">
    <input data-testid="chat-input" placeholder="Say something..." style="width:90%;margin:8px"></form>
    </div></div></div>
    <video muted></video>
    <div role="dialog" style="position:fixed;left:520px;top:300px;padding:16px">Turn on notifications for this show? <button onclick="this.parentElement.remove()">Not now</button></div>
    <div data-testid="dialog-content" style="position:fixed;left:600px;top:400px;padding:16px;visibility:visible">Get the app</div>
    <script>
    window.__wheelBlocked = false;
    document.addEventListener('wheel', (e) => { window.__wheelBlocked = true; e.preventDefault(); }, { passive: false });
    </script>
    <script>
    function add(u, t) {
      const d = document.createElement('div');
      d.setAttribute('data-testid', 'chat-message');
      d.style.cssText = 'display:flex;gap:8px;padding:8px 12px';
      d.innerHTML = '<a data-testid="chat-message-avatar-link" style="width:28px;height:28px;border-radius:14px;background:#ccc;display:inline-block;text-align:center">' + u[0] + '</a>'
        + '<button style="all:unset;display:flex;flex-direction:column"><div><span style="font-size:12px;color:#555">' + u + '</span></div><div style="font-size:14px">' + t + '</div></button>';
      document.querySelector('[data-testid=virtuoso-item-list]').appendChild(d);
    }
    add('j4zma', 'Is the next one a booster box?');
    add('collector.jane', 'That Charizard pull was crazy');
    add('toreymcc', '@honeydab3d can you do a run on the slabs?');
    add('slowpay_sam', 'my card should go through now');
    setTimeout(() => add('collector.jane', 'one more pack please'), 1500);
    </script></body></html>
    """

    private func loadSelfTestPage() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hs-chat-test/live")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("show.html")
        try? Data(ChatController.selfTestPage.utf8).write(to: file)
        showID = "self-test"
        showTitle = "Self-test show"
        hasPage = true
        webView.loadFileURL(file, allowingReadAccessTo: dir)
    }

    func selfCheck(_ done: @escaping ([String: Any]) -> Void) {
        replyTo("collector.jane")
        let replyDraft = draft
        let js = """
        const r = {
          chat: document.documentElement.classList.contains('hs-chat'),
          badges: [...document.querySelectorAll('.hs-badge')].map(b => b.textContent),
          mentions: document.querySelectorAll('.hs-mention').length,
          videoPaused: [...document.querySelectorAll('video')].every(v => v.paused && v.muted),
          dialogVisible: (() => { const d = document.querySelector('[role=dialog]'); return !!d && getComputedStyle(d).visibility === 'visible'; })(),
          whatnotBoxHidden: (() => { const i = document.querySelector('[data-testid=chat-input]'); return !!i && i.offsetParent === null; })(),
          popupShown: (() => { const d = document.querySelector('[data-testid=dialog-content]'); if (!d) return false; const b = d.getBoundingClientRect(); return getComputedStyle(d).visibility === 'visible' && b.left < 40; })()
        };
        const m = document.querySelector('[data-testid=chat-message]');
        m.dispatchEvent(new WheelEvent('wheel', { deltaY: -120, bubbles: true, cancelable: true }));
        r.chatScrollBlocked = window.__wheelBlocked;
        r.send = window.__hs ? await window.__hs.send('hello from the self-test') : 'no script';
        r.sentShown = [...document.querySelectorAll('[data-testid=chat-message]')].some(m => m.innerText.includes('hello from the self-test'));
        return JSON.stringify(r);
        """
        webView.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { result in
            var out: [String: Any] = [:]
            switch result {
            case .success(let v):
                if let s = v as? String, let d = s.data(using: .utf8),
                   let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { out = j }
            case .failure(let e):
                out["error"] = e.localizedDescription
            }
            out["chat_showing_reported"] = self.chatShowing
            out["input_available_reported"] = self.inputAvailable
            out["window_on_top"] = self.window?.level == .floating
            out["reply_draft"] = replyDraft
            done(out)
        }
    }
}

/// Holds the web view. On a live show page the web view is laid out wider than the window
/// (Whatnot only shows its chat panel on wide screens) and only the left part shows.
final class ChatHostView: NSView {
    let chat: ChatController
    var zoom: CGFloat = 1 { didSet { if zoom != oldValue { needsLayout = true } } }

    init(chat: ChatController) {
        self.chat = chat
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        chat.webView.removeFromSuperview()
        addSubview(chat.webView)
        chat.host = self
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let wv = chat.webView
        if wv.pageZoom != zoom { wv.pageZoom = zoom }
        let width = chat.onShowPage ? max(bounds.width, 1400 * zoom) : bounds.width
        wv.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        chat.pushWidth(bounds.width / zoom)
    }
}

struct ChatWebHost: NSViewRepresentable {
    let chat: ChatController
    let zoom: Double

    func makeNSView(context: Context) -> ChatHostView { ChatHostView(chat: chat) }

    func updateNSView(_ view: ChatHostView, context: Context) { view.zoom = CGFloat(zoom) }
}

/// Finds the SwiftUI window's NSWindow (to keep it on top).
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = AccessorView()
        v.onWindow = onWindow
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class AccessorView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = window { DispatchQueue.main.async { self.onWindow?(w) } }
        }
    }
}

/// The "Whatnot Chat" window.
struct ChatWindowView: View {
    @EnvironmentObject var m: AppModel
    @StateObject private var chat = ChatController()
    @State private var link = ""
    @State private var linkError = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            ZStack {
                ChatWebHost(chat: chat, zoom: m.cfg.chatZoom)
                    .opacity(chat.hasPage ? 1 : 0)
                if !chat.hasPage { waiting }
            }
            if chat.hasPage && chat.chatShowing { messageBox }
        }
        .frame(minWidth: 280, minHeight: 320)
        .background(WindowAccessor { w in chat.window = w })
        .onAppear { chat.attach(m) }
        .onChange(of: m.liveShow) { chat.liveShowChanged($0) }
        .onChange(of: m.cfg.chatOnTop) { _ in chat.applyOnTop() }
        .onChange(of: m.cfg.chatBadges) { _ in chat.pushOptions() }
        .onChange(of: m.cfg.chatMentions) { _ in chat.pushOptions() }
        .onChange(of: m.buyerVersion) { _ in chat.pushOptions() }
        .onChange(of: chat.focusRequest) { _ in typing = true }
    }

    private var messageBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack(spacing: 6) {
                TextField(chat.inputAvailable ? "Say something…" : "Sign in to Whatnot to chat (⋯ menu)", text: $chat.draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                    .onSubmit { chat.send() }
                    .onChange(of: chat.draft) { _ in if !chat.sendProblem.isEmpty { chat.sendProblem = "" } }
                Button { chat.send() } label: {
                    if chat.sending { ProgressView().controlSize(.small) } else { Image(systemName: "paperplane.fill") }
                }
                .help("Send")
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            if !chat.sendProblem.isEmpty {
                Text(chat.sendProblem)
                    .font(.caption)
                    .foregroundColor(Theme.bad)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.bottom, 8)
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Text(chat.hasPage ? (chat.showTitle.isEmpty ? "Whatnot chat" : chat.showTitle) : "Whatnot chat")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(isOn: $m.cfg.chatOnTop) { Image(systemName: m.cfg.chatOnTop ? "pin.fill" : "pin") }
                .toggleStyle(.button)
                .help("Keep the chat on top of other windows")
            Button { m.cfg.chatZoom = max(0.7, ((m.cfg.chatZoom - 0.1) * 10).rounded() / 10) } label: {
                Image(systemName: "textformat.size.smaller")
            }
            .help("Smaller text")
            Button { m.cfg.chatZoom = min(2.0, ((m.cfg.chatZoom + 0.1) * 10).rounded() / 10) } label: {
                Image(systemName: "textformat.size.larger")
            }
            .help("Bigger text")
            Toggle(isOn: $m.cfg.chatBadges) { Image(systemName: "tag") }
                .toggleStyle(.button)
                .help("Show what buyers bought next to their names")
            Menu {
                Button("Close Whatnot pop-up") { chat.closePopups() }
                Button("Reload chat") { chat.reload() }
                Button("Back to the chat") { chat.backToChat() }
                Button("Open in browser") { chat.openInBrowser() }
                Divider()
                Button("Sign in to Whatnot…") { chat.signIn() }
                Divider()
                Toggle("Highlight messages that mention me", isOn: $m.cfg.chatMentions)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private var waiting: some View {
        VStack(spacing: 12) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text("Waiting for your show to go live…")
                .font(.headline)
            Text("The chat opens by itself when your Whatnot show starts. Or paste a show link:")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                TextField("whatnot.com/live/…", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(openLink)
                    .onChange(of: link) { _ in linkError = false }
                Button("Open", action: openLink)
            }
            if linkError {
                Text("That isn't a Whatnot show link.").font(.caption).foregroundColor(Theme.bad)
            }
            Button("Sign in to Whatnot…") { chat.signIn() }
                .buttonStyle(.link)
                .padding(.top, 4)
            Text("Sign in once so you can chat. HammerSlip remembers it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: 360)
    }

    private func openLink() {
        if !chat.openLink(link) { linkError = true }
    }
}

/// Opens the chat window (for menus that can't hold the environment themselves).
struct PopOutChatCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Pop Out Chat") { openWindow(id: "chat") }
            .keyboardShortcut("c", modifiers: [.command, .shift])
    }
}
