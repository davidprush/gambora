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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        ProcessInfo.processInfo.environment["GAMBORA_MENU_DUMP"] == nil
    }

    /// Test and render hook: with GAMBORA_MENU_DUMP set to a path, the app stays out of the
    /// Dock and off the screen, writes its real menu bar as text, and quits.
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let path = ProcessInfo.processInfo.environment["GAMBORA_MENU_DUMP"] else { return }
        NSApp.setActivationPolicy(.prohibited)
        for window in NSApp.windows { window.orderOut(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for window in NSApp.windows { window.orderOut(nil) }
            var lines: [String] = []
            func walk(_ menu: NSMenu, _ depth: Int) {
                for item in menu.items {
                    if item.isSeparatorItem { lines.append(String(repeating: "  ", count: depth) + "---"); continue }
                    var key = ""
                    if !item.keyEquivalent.isEmpty {
                        let f = item.keyEquivalentModifierMask
                        key = " [" + (f.contains(.control) ? "^" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "") + item.keyEquivalent + "]"
                    }
                    lines.append(String(repeating: "  ", count: depth) + item.title + key + (item.isHidden ? " (hidden)" : ""))
                    if let sub = item.submenu { walk(sub, depth + 1) }
                }
            }
            if let main = NSApp.mainMenu { walk(main, 0) }
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
            if let folder = ProcessInfo.processInfo.environment["GAMBORA_MENU_RENDER"], let main = NSApp.mainMenu {
                MenuPictureRenderer.renderAll(main, to: URL(fileURLWithPath: folder, isDirectory: true))
            }
            exit(0)
        }
    }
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
