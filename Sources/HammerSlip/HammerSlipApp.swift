import AppKit
import HammerSlipCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared?.shutdown()
    }
}

@main
struct HammerSlipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("\(AppInfo.name)  v\(AppInfo.version)", id: "main") {
            MainView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1040, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { model.checkUpdates(manual: true) }
            }
        }
    }
}
