import AppKit
import HammerSlipCore

/// Used by the automated build (never in normal use): check the built app works on this Mac,
/// switch to dark mode and open Printer Settings for a second screenshot, write a report and
/// quit. Started when HAMMERSLIP_SELF_TEST names the report file.
enum SelfTest {
    static func run(_ m: AppModel, reportPath: String) {
        var report: [String: Any] = [
            "platform": ProcessInfo.processInfo.operatingSystemVersionString,
            "version": AppInfo.version,
        ]

        m.after(1.5) {
            report["label_font_bold"] = LabelRenderer.fontName(bold: true)
            report["label_font_regular"] = LabelRenderer.fontName(bold: false)
            let t0 = Date()
            report["printers"] = CUPS.listPrinters()
            report["printer_lookup_seconds"] = (Date().timeIntervalSince(t0) * 100).rounded() / 100
            var lc = LabelConfig()
            lc.footerText = ""
            let img = LabelRenderer.render(username: "selftest_buyer", label: lc, item: "FREE XBOX",
                                           giveaway: true, footer: "Thanks for watching!")
            try? ImageTools.savePNG(img, to: AppInfo.dataDir.appendingPathComponent("selftest_label.png"))
            if let pdf = try? ImageTools.labelPDF(img, pageMM: (62, 29)) {
                report["label_pdf_bytes"] = ((try? FileManager.default.attributesOfItem(atPath: pdf.path)[.size]) as? Int) ?? 0
                try? FileManager.default.removeItem(at: pdf)
            }
            report["data_dir"] = AppInfo.dataDir.path
            report["giveaway_choices"] = GiveawayMode.allCases.map(\.title)
            m.cfg.label.footerText = "Thanks for watching!"
            // Send a real test print through the printer (on the build machine, a stand-in
            // printer that never prints), so the whole printing path gets exercised.
            m.refreshPrinters()
            report["selected_printer"] = m.printerName
            if !m.printerName.isEmpty {
                m.cfg.dryRun = false
                m.cfg.printers[m.printerName] = PrinterSettings(labelSize: "29x62mm")
                m.testPrint()
            }
            m.addRow("tidepodsgud", "printed", "FREE XBOX", isOrder: true, price: "Giveaway", giveaway: true)
            m.addRow("nbaumamn808", "printed", "Fully Functional Device #4", isOrder: true, price: "$235")
            // The pop-out chat, on a stand-in for Whatnot's live page.
            m.sellerUsername = "honeydab3d"
            m.buyerStats["collector.jane"] = BuyerStat(count: 3, total: 62, waiting: false)
            m.buyerVersion += 1
            m.chatRequest += 1
            m.onApiSale(WhatnotSale(id: "1", user: "slowpay_sam", title: "Booster box", price: "$90",
                                    giveaway: false, showID: "", type: "auction", status: "pending",
                                    createdAt: "", outcome: .waiting))

            m.after(6) {
                let win = NSApp.windows.first { $0.isVisible && $0.title.hasPrefix(AppInfo.name) }
                report["window_shown"] = win != nil
                report["menu_bar_icon"] = NSApp.windows.contains {
                    String(describing: type(of: $0)).contains("StatusBar")
                }
                report["notifications_setting"] = m.cfg.notifications
                if let w = win { report["window_size"] = "\(Int(w.frame.width))x\(Int(w.frame.height))" }
                // The app follows the Mac's setting; show it in Dark mode for the second screenshot.
                report["follows_system_appearance"] = NSApp.appearance == nil
                NSApp.appearance = NSAppearance(named: .darkAqua)
                m.openPrinterSettings()

                m.after(6) {
                    report["settings_window_options"] = m.selfTestNotes["settings_window_options"] ?? NSNull()
                    report["settings_sheet_shown"] = m.showPrinterSettings
                    report["sales_rows"] = m.rows.map { [$0.user, $0.status] }
                    report["status"] = m.status
                    report["printing_log"] = (try? String(contentsOf: AppInfo.printLogURL, encoding: .utf8))
                        .map { String($0.suffix(2000)) } ?? NSNull()
                    m.showPrinterSettings = false
                    NSApp.appearance = nil
                    m.cfg.label.footerText = ""
                    m.cfg.save()
                    if let data = try? JSONSerialization.data(withJSONObject: report,
                                                              options: [.prettyPrinted, .sortedKeys]) {
                        try? data.write(to: URL(fileURLWithPath: reportPath))
                    }
                    func finish() {
                        if let data = try? JSONSerialization.data(withJSONObject: report,
                                                                  options: [.prettyPrinted, .sortedKeys]) {
                            try? data.write(to: URL(fileURLWithPath: reportPath))
                        }
                        // Quit exactly as an update does, with the "Installing…" window showing.
                        m.updatingText = "Installing… the app will reopen by itself."
                        m.after(1.5) { m.quitForUpdate() }
                    }
                    var done = false
                    if let chat = ChatController.current {
                        chat.selfCheck { r in
                            if done { return }
                            done = true
                            report["chat"] = r
                            finish()
                        }
                        m.after(5) { if !done { done = true; report["chat"] = "no answer"; finish() } }
                    } else {
                        report["chat"] = "chat window didn't open"
                        finish()
                    }
                }
            }
        }
    }
}
