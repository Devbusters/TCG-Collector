import SwiftUI

@main
struct TCGCollectorApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("TCG Collector", id: "main") {
            ContentView(model: delegate.model)
        }
        .defaultSize(width: 1100, height: 750)
        .commands { WorkspaceCommands(app: delegate.model) }

        Settings { SettingsView(app: delegate.model) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        model.workspace?.prepareToQuit()
    }
}
