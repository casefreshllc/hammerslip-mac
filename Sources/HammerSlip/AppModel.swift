import AppKit
import HammerSlipCore
import SwiftUI

/// One row of the sales list.
struct SaleRow: Identifiable, Hashable {
    let id = UUID()
    let time: String
    var user: String
    var status: String
    var item: String
    var price: String
    var giveaway: Bool
    var labelItem: String      // what goes under the name on the label ("" for test/manual prints)
}

enum PrintSource { case sale, list, manual, test }

struct AlertButton: Identifiable {
    let id = UUID()
    let title: String
    var role: ButtonRole?
    var action: () -> Void = {}
}

struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var buttons: [AlertButton] = []
}

/// Everything the main window shows, and what its buttons do. Used only on the main thread;
/// background work (the Whatnot watcher, printing, update checks) hands results back to it
/// with DispatchQueue.main.
final class AppModel: ObservableObject {
    static weak var shared: AppModel?

    @Published var cfg: AppConfig { didSet { if cfg != oldValue { scheduleSave() } } }
    @Published var rows: [SaleRow] = []
    @Published var selection = Set<UUID>()
    @Published var armed = false
    @Published var printers: [String] = []
    @Published var printerName = ""
    @Published var status = "Ready." { didSet { note("status", status) } }
    @Published var connText = "Connecting to Whatnot…" { didSet { note("whatnot", connText) } }
    @Published var connLevel = ConnLevel.warn
    @Published var count = 0
    @Published var alert: AlertInfo?
    @Published var showWhatnot = false
    @Published var showPrinterSettings = false
    @Published var showManualPrint = false
    @Published var updateTitle = "Check for updates"
    @Published var checkingUpdates = false
    @Published var updatingText: String?
    @Published var liveShow: LiveShow?          // your show that's live now (for the chat)
    @Published var buyerVersion = 0             // changes whenever buyerStats does
    @Published var chatRequest = 0              // opens the chat window (self-test)
    var buyerStats: [String: BuyerStat] = [:]   // lowercased username -> what they bought
    var sellerUsername: String?

    private(set) var eventLog: [(Date, String)] = []
    private var lastNoted: [String: String] = [:]
    private var labeledUsers = Set<String>()    // buyers with a label since the app opened
    private var printedOK = Set<String>()       // ...whose label actually came out
    private var waitingRows: [String: UUID] = [:]
    private var feed: WhatnotFeed?
    private var feedID = UUID()
    private var updateInfo: Updater.Info?
    private let printQueue = DispatchQueue(label: "HammerSlip.printing")
    private var started = false
    private var saveWork: DispatchWorkItem?
    private var activity: NSObjectProtocol?

    let selfTestPath = ProcessInfo.processInfo.environment["HAMMERSLIP_SELF_TEST"]
    var selfTesting: Bool { selfTestPath != nil }
    var selfTestNotes: [String: Any] = [:]

    init() {
        cfg = AppConfig.load()
        AppModel.shared = self
    }

    // MARK: start and stop

    func start() {
        if started { return }
        started = true
        SalesLog.retireOld()
        refreshPrinters()
        if let path = selfTestPath {
            connText = "Not connected (self-test)."
            SelfTest.run(self, reportPath: path)
            return
        }
        Notifier.setUp()
        after(0.5) { self.apiRestart(askIfMissing: true) }
        after(4) { self.checkUpdates(manual: false) }
    }

    func after(_ seconds: Double, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func shutdown() {
        saveWork?.cancel()
        cfg.save()
        feed?.stop()
    }

    private func scheduleSave() {
        // Settings are used right away; saved a moment later (typing in the bottom line).
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.cfg.save() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func note(_ source: String, _ text: String) {
        if lastNoted[source] == text { return }
        lastNoted[source] = text
        log("[\(source)] \(text)")
    }

    func log(_ text: String) {
        eventLog.append((Date(), text))
        if eventLog.count > 500 { eventLog.removeFirst(eventLog.count - 500) }
    }

    // MARK: settings

    func setArmed(_ on: Bool) {
        armed = on
        if on {
            status = "Printing is ON. New sales will print automatically."
            // Keep macOS from slowing the app down while it's behind the browser.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Printing Whatnot sales")
        } else {
            status = "Printing is OFF. Sales are listed but not printed."
            if let a = activity { ProcessInfo.processInfo.endActivity(a) }
            activity = nil
        }
    }

    // MARK: printers

    func refreshPrinters() {
        let names = CUPS.listPrinters()
        printers = names
        if let found = CUPS.findPrinter(preferred: cfg.printerName, among: names) {
            printerName = found
        } else if let first = names.first {
            printerName = first
        }
        if names.isEmpty {
            status = "No printers found. Add your label printer to the Mac (System Settings → Printers & "
                + "Scanners), or use 'Don't print' to test."
        }
    }

    /// The printer picked from the list: remembered for next time.
    func choosePrinter(_ name: String) {
        printerName = name
        cfg.printerName = name
    }

    func openPrinterSettings() {
        if printerName.isEmpty && !cfg.dryRun {
            alert = AlertInfo(title: "Printer Settings", message: "Pick a printer first (or click Refresh).")
            return
        }
        showPrinterSettings = true
    }

    func saveSettings(_ st: PrinterSettings) {
        cfg.printers[printerName] = st
        cfg.save()
        status = "Printer settings saved: \(st.size.name) labels, \(st.orientation)\(st.flip ? ", flipped" : "")."
    }

    // MARK: the Whatnot connection

    func apiRestart(askIfMissing: Bool = false) {
        feed?.stop()
        feed = nil
        let s = WhatnotSettings.load()
        if !s.token.isEmpty && !selfTesting {
            setConn("Connecting to Whatnot…", .warn)
            let id = UUID()
            feedID = id
            let f = WhatnotFeed(
                client: WhatnotClient(token: s.token), liveOnly: s.liveOnly,
                onSale: { sale in DispatchQueue.main.async { [weak self] in
                    if self?.feedID == id { self?.onApiSale(sale) } } },
                onState: { text, level in DispatchQueue.main.async { [weak self] in
                    if self?.feedID == id { self?.setConn(text, level) } } })
            f.onLive = { shows in DispatchQueue.main.async { [weak self] in
                if self?.feedID == id, let s = shows.first { self?.liveShow = LiveShow(id: s.id, title: s.title) } } }
            feed = f.start()
        } else {
            feedID = UUID()
            setConn("Not connected. Click 'Whatnot API…' at the bottom to connect your Whatnot account.", .bad)
            if askIfMissing && !selfTesting { showWhatnot = true }
        }
    }

    func setConn(_ text: String, _ level: ConnLevel) {
        if level == .bad && connLevel != .bad && feed != nil {
            Notifier.post("Whatnot connection problem", text)
        }
        connText = text
        connLevel = level
        if let u = feed?.username, u != "?", u != sellerUsername {
            sellerUsername = u
            buyerVersion += 1
        }
    }

    /// An order from Whatnot whose payment has settled (or is taking a while).
    func onApiSale(_ sale: WhatnotSale) {
        let user = sale.user.isEmpty ? "?" : sale.user
        log("[whatnot] order \(sale.id) \(sale.type) \(sale.status) -> \(sale.outcome.rawValue) (created \(sale.createdAt))")
        noteBuyer(sale)
        if sale.outcome == .waiting {
            waitingRows[sale.id] = addRow(user, "waiting for payment…", sale.title, isOrder: true,
                                          price: sale.price, giveaway: sale.giveaway)
            return
        }
        if let row = waitingRows.removeValue(forKey: sale.id) {
            rows.removeAll { $0.id == row }
            selection.remove(row)
        }
        switch sale.outcome {
        case .failed:
            addRow(user, "✗ payment failed", sale.title, isOrder: true, price: sale.price, giveaway: sale.giveaway)
            status = "\(clock(seconds: true))  @\(user)'s payment didn't go through, so no label was printed."
            Notifier.post("Payment didn't go through",
                          "@\(user)'s payment\(sale.title.isEmpty ? "" : " for \(sale.title)") was declined, so no label was printed.")
        case .gaveUp:
            addRow(user, "✗ never paid", sale.title, isOrder: true, price: sale.price)
        default:
            if sale.user.isEmpty {
                addRow("?", "⚠ no buyer name", sale.title.isEmpty ? "(order without a buyer name)" : sale.title,
                       isOrder: true, price: sale.price)
                status = "Whatnot didn't send the buyer's username. Give your token permission to read customers (Whatnot API…)."
                return
            }
            handleSale(user: sale.user, title: sale.title, price: sale.price, giveaway: sale.giveaway)
        }
    }

    /// Keeps track of what each buyer has bought this session (badges in the chat).
    func noteBuyer(_ sale: WhatnotSale) {
        let key = sale.user.lowercased()
        if key.isEmpty { return }
        var st = buyerStats[key] ?? BuyerStat()
        switch sale.outcome {
        case .waiting:
            st.waiting = true
        case .paid:
            st.count += 1
            st.total += Double(sale.price.replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: ",", with: "")) ?? 0
            st.waiting = false
        case .failed, .gaveUp:
            st.waiting = false
        }
        if st.count == 0 && !st.waiting {
            buyerStats[key] = nil
        } else {
            buyerStats[key] = st
        }
        buyerVersion += 1
    }

    /// A new paid sale: print it or list it.
    func handleSale(user: String, title: String, price: String, giveaway: Bool) {
        if giveaway && cfg.giveaways == .never {
            addRow(user, "not printed (giveaway)", title, isOrder: true, price: price, giveaway: true)
            return
        }
        if !armed {
            addRow(user, "not printed (off)", title, isOrder: true, price: price, giveaway: giveaway)
            return
        }
        let key = user.lowercased()
        if shouldPrint(isGiveaway: giveaway, alreadyLabeled: labeledUsers.contains(key),
                       printEverySale: cfg.printEverySale, giveawayMode: cfg.giveaways) {
            // Any label (sale or giveaway) counts as this buyer's label for the session.
            labeledUsers.insert(key)
            let id = addRow(user, "printing…", title, isOrder: true, price: price, giveaway: giveaway)
            enqueuePrint(rowID: id, user: user, source: .sale)
        } else {
            addRow(user, "already has a label", title, isOrder: true, price: price, giveaway: giveaway)
        }
    }

    // MARK: the sales list

    func clock(seconds: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = seconds ? "h:mm:ss a" : "h:mm a"
        return f.string(from: Date())
    }

    @discardableResult
    func addRow(_ user: String, _ status: String, _ text: String, isOrder: Bool = false, price: String = "",
                giveaway: Bool = false) -> UUID {
        let row = SaleRow(time: clock(seconds: true), user: user, status: status, item: text, price: price,
                          giveaway: giveaway, labelItem: isOrder ? text : "")
        rows.insert(row, at: 0)
        log("[sales list] \(user) | \(status) | \(text) | \(price)")
        SalesLog.append(user: user, status: status, item: text, price: price, source: isOrder ? "order" : "")
        return row.id
    }

    func setRowStatus(_ id: UUID, _ status: String) {
        if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].status = status }
    }

    // MARK: printing

    func enqueuePrint(rowID: UUID, user: String, source: PrintSource, settings override: PrinterSettings? = nil) {
        let row = rows.first { $0.id == rowID }
        let item = row?.labelItem ?? "", giveaway = row?.giveaway ?? false
        let pname = printerName
        let st = override ?? cfg.settings(for: pname)
        let labelCfg = cfg.label, dry = cfg.dryRun
        printQueue.async { [weak self] in
            var result: String
            var printed = false, ok = false
            do {
                var img = LabelRenderer.render(username: user, label: labelCfg, item: item, giveaway: giveaway,
                                               size: st.pixels)
                if st.flip { img = ImageTools.rotated180(img) }
                try ImageTools.saveCopy(img, username: user)
                if dry {
                    result = "saved (no print)"
                } else {
                    if pname.isEmpty { throw AppError("no printer selected") }
                    try CUPS.printLabel(img, printer: pname, jobName: "HammerSlip - \(user)", settings: st)
                    result = "printed"
                    printed = true
                }
                ok = true
            } catch {
                result = "ERROR: \(error.localizedDescription)"
            }
            let message = result
            DispatchQueue.main.async {
                self?.printFinished(rowID: rowID, user: user, source: source, result: message, ok: ok, printed: printed)
            }
        }
    }

    private func printFinished(rowID: UUID, user: String, source: PrintSource, result: String, ok: Bool, printed: Bool) {
        let key = user.lowercased()
        if ok {
            if source != .test {
                labeledUsers.insert(key)
                printedOK.insert(key)
                if printed { count += 1 }
            }
        } else {
            status = "Print failed for \(user): \(result.replacingOccurrences(of: "ERROR: ", with: ""))"
            Notifier.post("Label didn't print", "@\(user): \(result.replacingOccurrences(of: "ERROR: ", with: ""))")
            if source == .sale && !printedOK.contains(key) {
                // They have no label that actually came out, so let their next purchase print.
                labeledUsers.remove(key)
            }
        }
        setRowStatus(rowID, result)
    }

    /// A test label. `settings` lets the Printer Settings window test choices before saving.
    func testPrint(settings: PrinterSettings? = nil) {
        let id = addRow("test_buyer123", "printing…", "(test print)")
        enqueuePrint(rowID: id, user: "test_buyer123", source: .test, settings: settings)
    }

    func manualPrint(_ name: String) {
        let user = String(name.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "@" }))
        if user.isEmpty { return }
        let id = addRow(user, "printing…", "(printed by hand)")
        enqueuePrint(rowID: id, user: user, source: .manual)
    }

    /// Print (or reprint) these sales, oldest first, updating their rows.
    func printRows(_ ids: Set<UUID>) {
        if ids.isEmpty {
            alert = AlertInfo(title: "Print selected", message: "Click a sale in the list first.")
            return
        }
        for row in rows.reversed() where ids.contains(row.id) {
            if row.user == "?" {
                alert = AlertInfo(title: "Print selected", message: "That row has no buyer name. Check the order "
                                  + "in Whatnot and use 'Print a name…' instead.")
                continue
            }
            setRowStatus(row.id, "printing…")
            enqueuePrint(rowID: row.id, user: row.user, source: .list)
        }
    }

    // MARK: bottom buttons

    func openFilesFolder() {
        NSWorkspace.shared.open(AppInfo.dataDir)
    }

    func askSaveDiagnostics() {
        alert = AlertInfo(
            title: "Save diagnostics",
            message: "This saves a diagnostics file to send for help. It has the app's settings, versions, "
                + "printer details and recent messages, with buyers' usernames left out.\n\nAlso include "
                + "this session's sales log? It helps with sales that didn't print, but contains buyers' usernames.",
            buttons: [AlertButton(title: "Include sales log") { self.saveDiagnostics(includeSales: true) },
                      AlertButton(title: "Don't include") { self.saveDiagnostics(includeSales: false) },
                      AlertButton(title: "Cancel", role: .cancel)])
    }

    func diagnosticsInfo() -> [String] {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var arch = "unknown"
        #if arch(arm64)
        arch = "Apple Silicon"
        #elseif arch(x86_64)
        arch = "Intel"
        #endif
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return [
            "Saved:              \(f.string(from: Date()))",
            "App version:        \(AppInfo.version) (Swift)",
            "Whatnot:            \(feed == nil ? "not connected" : connText)",
            "System:             macOS \(os) (\(arch))",
            "Data folder:        \(AppInfo.dataDir.path)",
            "",
            "Printing on:        \(armed)   Don't print (save image only): \(cfg.dryRun)",
            "Print Every Sale:   \(cfg.printEverySale)   Giveaways: \(cfg.giveaways.title)",
            "",
            "Selected printer:   \(printerName.isEmpty ? "(none)" : printerName)",
            "Printers:           \(printers.isEmpty ? "(none found)" : printers.joined(separator: "; "))",
        ]
    }

    func saveDiagnostics(includeSales: Bool) {
        let input = Diagnostics.Input(info: diagnosticsInfo(), events: eventLog,
                                      buyers: labeledUsers.union(rows.map(\.user)), config: cfg.jsonData(),
                                      printerName: printerName, includeSales: includeSales)
        do {
            let url = try Diagnostics.save(input)
            status = "Diagnostics saved: \(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
            after(0.3) {
                self.alert = AlertInfo(title: "Save diagnostics",
                                       message: "Saved \(url.lastPathComponent) in the Diagnostics folder (now open).")
            }
        } catch {
            alert = AlertInfo(title: "Save diagnostics", message: "Couldn't save the diagnostics file:\n\(error.localizedDescription)")
        }
    }

    // MARK: updates

    func checkUpdates(manual: Bool) {
        if manual {
            checkingUpdates = true
            updateTitle = "Checking…"
        }
        Task.detached {
            var info: Updater.Info?, err: String?
            do { info = try await Updater.check() } catch { err = error.localizedDescription }
            let (i, e) = (info, err)
            DispatchQueue.main.async { [weak self] in self?.updateChecked(i, e, manual: manual) }
        }
    }

    private func updateChecked(_ info: Updater.Info?, _ error: String?, manual: Bool) {
        checkingUpdates = false
        updateTitle = updateInfo.map { "Update to \($0.version)" } ?? "Check for updates"
        guard let info = info else {
            if manual {
                alert = AlertInfo(title: "Check for updates",
                                  message: "Couldn't check for updates right now.\n\n\(error ?? "")")
            }
            return
        }
        if !Updater.isNewer(info.version) {
            if manual {
                alert = AlertInfo(title: "Check for updates", message: "You have the latest version (\(AppInfo.version)).")
            }
            return
        }
        updateInfo = info
        updateTitle = "Update to \(info.version)"
        if !manual {
            status = "Version \(info.version) is available. Click 'Update to \(info.version)' at the bottom when you're not in a show."
            Notifier.post("HammerSlip \(info.version) is available", "Click 'Update to \(info.version)' when you're not in a show.")
            return
        }
        if info.url == nil {
            alert = AlertInfo(title: "Check for updates", message: "Version \(info.version) is available, but not for this Mac yet.")
            return
        }
        let warn = armed ? "\n\nPrinting is ON. Updating closes the app, so sales won't print until it reopens (about a minute)." : ""
        alert = AlertInfo(
            title: "Update available",
            message: "Version \(info.version) is available (you have \(AppInfo.version)).\n\nUpdate now? The app "
                + "will download it, close, update and reopen by itself. Your settings and sales logs are kept.\(warn)",
            buttons: [AlertButton(title: "Update now") { self.startUpdate(info) },
                      AlertButton(title: "Not now", role: .cancel)])
    }

    private func startUpdate(_ info: Updater.Info) {
        updatingText = "Downloading version \(info.version)…"
        Task.detached {
            do {
                let dmg = try await Updater.download(info)
                DispatchQueue.main.async { [weak self] in
                    self?.updatingText = "Installing… the app will reopen by itself."
                    do {
                        try Updater.install(dmg: dmg)
                        self?.quitForUpdate()
                    } catch {
                        self?.updateFailed(error.localizedDescription)
                    }
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { [weak self] in self?.updateFailed(message) }
            }
        }
    }

    /// Quit so the update can be installed. The "Installing…" window is closed first (macOS
    /// won't quit an app while it's showing), and if anything still keeps the app open, it
    /// exits anyway after a few seconds, so the update never waits.
    func quitForUpdate() {
        updatingText = nil
        showPrinterSettings = false
        showWhatnot = false
        showManualPrint = false
        alert = nil
        shutdown()
        after(0.6) { NSApp.terminate(nil) }
        after(4) { exit(0) }
    }

    private func updateFailed(_ message: String) {
        updatingText = nil
        after(0.3) { self.alert = AlertInfo(title: "Update", message: "The update didn't install.\n\n\(message)") }
    }
}
