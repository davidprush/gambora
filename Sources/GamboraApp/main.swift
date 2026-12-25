import AppKit
import GamboraUI
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationWillTerminate(_ notification: Notification) {
        model?.prepareToQuit()
        // Lets the goodbye reach the other Mac.
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct GamboraMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Gambora", id: "main") {
            RootView(model: model)
                .onOpenURL { model.open($0) }
                .onAppear {
                    delegate.model = model
                    TypingKeys.install()
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands { GamboraCommands(model: model) }
        Settings { SettingsView(model: model) }
    }
}

GamboraMain.main()
