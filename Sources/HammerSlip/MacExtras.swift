import AppKit
import HammerSlipCore
import SwiftUI
import UserNotifications

/// Mac notifications for things that need attention: a declined payment, a label that didn't
/// print, the Whatnot connection dropping, or a new version. macOS shows them only while
/// HammerSlip is in the background (e.g. behind the Whatnot show).
enum Notifier {
    private static var allowed = false

    static func setUp() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async { allowed = ok }
        }
    }

    static func post(_ title: String, _ body: String) {
        guard allowed, AppModel.shared?.cfg.notifications ?? false else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

/// The menu bar icon: filled while printing is on.
struct MenuBarIcon: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        Image(systemName: m.armed ? "printer.fill" : "printer")
    }
}

/// The menu bar icon's menu: status, start/stop, recent sales.
struct MenuBarMenu: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(m.connText)
        Text(m.armed ? "Printing is ON" : "Printing is OFF")
        Text("Labels this session: \(m.count)")
        Divider()
        Button(m.armed ? "Stop printing" : "Start printing sales") { m.setArmed(!m.armed) }
            .keyboardShortcut("p")
        Button("Test print") { m.testPrint() }
        Toggle("Don't print (save image only)", isOn: $m.cfg.dryRun)
        if !m.rows.isEmpty {
            Divider()
            Text("Recent sales")
            ForEach(m.rows.prefix(5)) { r in
                Text("\(r.time)   @\(r.user)  ·  \(r.status)")
            }
        }
        Divider()
        Button("Pop Out Chat") {
            openWindow(id: "chat")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Show HammerSlip Window") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Quit HammerSlip") { NSApp.terminate(nil) }
    }
}

/// HammerSlip → Settings… (⌘,)
struct SettingsView: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Show HammerSlip in the menu bar", isOn: $m.cfg.menuBar)
                Text("Start or stop printing from the menu bar. Closing the window keeps HammerSlip running and printing; quit it from the menu bar icon.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Toggle("Notifications", isOn: $m.cfg.notifications)
                Text("A notification when a payment is declined, a label doesn't print, the Whatnot connection drops, or an update is available. Shown while HammerSlip is in the background.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Pop-out chat") {
                Toggle("Keep the chat window on top of other windows", isOn: $m.cfg.chatOnTop)
                Toggle("Show what buyers bought next to their names", isOn: $m.cfg.chatBadges)
                Toggle("Highlight messages that mention me", isOn: $m.cfg.chatMentions)
                Stepper(value: $m.cfg.chatZoom, in: 0.7...2.0, step: 0.1) {
                    Text("Text size: \(Int((m.cfg.chatZoom * 100).rounded()))%")
                }
            }
            Section {
                LabeledContent("Appearance:") { Text("follows your Mac's Light/Dark setting") }
                LabeledContent("Whatnot token:") { Text("kept in your Mac's Keychain") }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .padding(.vertical, 8)
    }
}

/// For the automated build only: checks that a token saved in the Keychain by one build of
/// the app can be read by a newer build without a password prompt.
/// HAMMERSLIP_KEYCHAIN_TEST=write|read, result written to HAMMERSLIP_KEYCHAIN_TEST_OUT.
enum KeychainCheck {
    static func runIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["HAMMERSLIP_KEYCHAIN_TEST"], let out = env["HAMMERSLIP_KEYCHAIN_TEST_OUT"] else { return }
        Keychain.service = "com.casefresh.hammerslip.swift.buildtest"
        var result: String
        switch mode {
        case "write":
            result = Keychain.save("ci-token-123") ? "saved" : "save failed"
        case "cleanup":
            Keychain.delete()
            result = Keychain.read() == nil ? "deleted" : "still there"
        default:
            result = "read: " + (Keychain.read() ?? "nothing")
        }
        try? Data(result.utf8).write(to: URL(fileURLWithPath: out))
        exit(0)
    }
}
