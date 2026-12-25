import AppKit
import GamboraUI
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct GamboraMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Gambora", id: "main") {
            RootView(model: model)
                .onOpenURL { model.open($0) }
        }
        .defaultSize(width: 1440, height: 900)
        .commands { GamboraCommands(model: model) }
        Settings { SettingsView(model: model) }
    }
}

GamboraMain.main()
