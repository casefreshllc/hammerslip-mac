import AppKit
import HammerSlipCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With the menu bar icon on, closing the window keeps HammerSlip running (and printing).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(AppModel.shared?.cfg.menuBar ?? false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared?.shutdown()
    }
}

@main
struct HammerSlipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    init() {
        KeychainCheck.runIfAsked()
    }

    var body: some Scene {
        Window("\(AppInfo.name)  v\(AppInfo.version)", id: "main") {
            MainView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1040, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(before: .windowArrangement) {
                PopOutChatCommand()
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { model.checkUpdates(manual: true) }
            }
        }

        Window("Whatnot Chat", id: "chat") {
            ChatWindowView().environmentObject(model)
        }
        .defaultSize(width: 380, height: 680)

        Settings {
            SettingsView().environmentObject(model)
        }

        // Only write the setting when it really changes (writing it at all redraws the app).
        MenuBarExtra(isInserted: Binding(get: { model.cfg.menuBar },
                                         set: { if model.cfg.menuBar != $0 { model.cfg.menuBar = $0 } })) {
            MenuBarMenu().environmentObject(model)
        } label: {
            MenuBarIcon().environmentObject(model)
        }
    }
}
