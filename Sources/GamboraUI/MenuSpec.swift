import AppKit
import GamboraRenderer
import SwiftUI

/// One keyboard shortcut, kept identical to the build 17 menu bar.
public struct MenuShortcutSpec: Equatable, Sendable, CustomStringConvertible {
    public let key: String
    public let command: Bool
    public let shift: Bool
    public let option: Bool

    public init(_ key: String, command: Bool = true, shift: Bool = false, option: Bool = false) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
    }

    public var modifiers: EventModifiers {
        var m: EventModifiers = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        return m
    }

    public var keyEquivalent: KeyEquivalent {
        switch key {
        case "→": return .rightArrow
        case "←": return .leftArrow
        default: return KeyEquivalent(Character(key))
        }
    }

    /// Stable text such as "⌘⇧F", used by tests and the old-to-new map.
    public var description: String {
        (command ? "⌘" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + key.uppercased()
    }

    /// The same shortcut as AppKit shows it in a menu.
    public var appKitKeyEquivalent: String {
        switch key {
        case "→": return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case "←": return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        default: return key
        }
    }

    public var appKitModifiers: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        return m
    }
}

public extension View {
    /// Applies a shortcut from the menu specification, or none.
    @ViewBuilder func menuShortcut(_ shortcut: MenuShortcutSpec?) -> some View {
        if let shortcut { keyboardShortcut(shortcut.keyEquivalent, modifiers: shortcut.modifiers) } else { self }
    }
}

/// Every command of the build 17 menu bar, with the menu it lived in and its shortcut.
public struct LegacyMenuCommand: Equatable, Sendable {
    public let title: String
    public let oldMenu: String
    public let newPath: [String]
    public let shortcut: MenuShortcutSpec?
}

/// The 1.5.1 menu bar: exactly Gambora | File | Edit | View | Game | Window | Help.
public enum GamboraMenuSpec {
    public static let topLevel = ["Gambora", "File", "Edit", "View", "Game", "Window", "Help"]

    public static let newGame = MenuShortcutSpec("n")
    public static let undoMove = MenuShortcutSpec("u")
    public static let enterMove = MenuShortcutSpec("k")
    public static let hint = MenuShortcutSpec("h", shift: true)
    public static let flipBoard = MenuShortcutSpec("f", shift: true)
    public static let zoomIn = MenuShortcutSpec("+")
    public static let zoomOut = MenuShortcutSpec("-")
    public static let resetView = MenuShortcutSpec("0")
    public static let analyze = MenuShortcutSpec("a", shift: true)
    public static let joinCode = MenuShortcutSpec("j")
    public static let openReplay = MenuShortcutSpec("r")
    public static let playPause = MenuShortcutSpec("p")
    public static let nextMove = MenuShortcutSpec("→")
    public static let previousMove = MenuShortcutSpec("←")
    public static let branch = MenuShortcutSpec("b")
    public static let importPGN = MenuShortcutSpec("o")
    public static let exportPGN = MenuShortcutSpec("e")
    public static let fullscreen = MenuShortcutSpec("f", command: false)
    public static let hudLauncher = MenuShortcutSpec("l", option: true)
    public static let resetLayout = MenuShortcutSpec("0", option: true)
    public static let muteSounds = MenuShortcutSpec("m", shift: true)
    public static let settings = MenuShortcutSpec(",")

    public static func cameraPreset(_ preset: CameraPreset) -> MenuShortcutSpec {
        MenuShortcutSpec(String(preset.rawValue), command: false)
    }

    public static func hudPanel(_ key: Character) -> MenuShortcutSpec {
        MenuShortcutSpec(String(key), option: true)
    }

    /// Old location → new location for every build 17 command.
    public static let legacyCommands: [LegacyMenuCommand] = {
        var list: [LegacyMenuCommand] = [
            .init(title: "New Game…", oldMenu: "Game", newPath: ["File", "New Game…"], shortcut: newGame),
            .init(title: "Undo Move", oldMenu: "Game", newPath: ["Edit", "Undo Move"], shortcut: undoMove),
            .init(title: "Hint", oldMenu: "Game", newPath: ["Game", "Hint"], shortcut: hint),
            .init(title: "Enter Move…", oldMenu: "Game", newPath: ["Edit", "Enter Move…"], shortcut: enterMove),
            .init(title: "Offer Draw", oldMenu: "Game", newPath: ["Game", "Offer Draw"], shortcut: nil),
            .init(title: "Resign…", oldMenu: "Game", newPath: ["Game", "Resign…"], shortcut: nil),
            .init(title: "Copy Position (FEN)", oldMenu: "Game", newPath: ["Edit", "Copy Position (FEN)"], shortcut: nil),
            .init(title: "Copy Game (PGN)", oldMenu: "Game", newPath: ["File", "Copy Game (PGN)"], shortcut: nil),
            .init(title: "Flip Board", oldMenu: "Board", newPath: ["View", "Flip Board"], shortcut: flipBoard),
            .init(title: "Coordinates", oldMenu: "Board", newPath: ["View", "Coordinates"], shortcut: nil),
            .init(title: "Reflections", oldMenu: "Board", newPath: ["View", "Reflections"], shortcut: nil),
            .init(title: "Piece Set", oldMenu: "Board", newPath: ["View", "Piece Set"], shortcut: nil),
            .init(title: "Board Material", oldMenu: "Board", newPath: ["View", "Board Material"], shortcut: nil),
        ]
        for preset in CameraPreset.allCases {
            list.append(.init(title: "\(preset.title) View", oldMenu: "Camera", newPath: ["View", "Camera", "\(preset.title) View"], shortcut: cameraPreset(preset)))
        }
        list += [
            .init(title: "Zoom In", oldMenu: "Camera", newPath: ["View", "Camera", "Zoom In"], shortcut: zoomIn),
            .init(title: "Zoom Out", oldMenu: "Camera", newPath: ["View", "Camera", "Zoom Out"], shortcut: zoomOut),
            .init(title: "Reset View", oldMenu: "Camera", newPath: ["View", "Camera", "Reset View"], shortcut: resetView),
            .init(title: "Difficulty…", oldMenu: "AI", newPath: ["Game", "AI", "Difficulty…"], shortcut: nil),
            .init(title: "Level for Next Game", oldMenu: "AI", newPath: ["Game", "AI", "Level for Next Game"], shortcut: nil),
            .init(title: "Personality", oldMenu: "AI", newPath: ["Game", "AI", "Personality"], shortcut: nil),
            .init(title: "Thinking Time", oldMenu: "AI", newPath: ["Game", "AI", "Thinking Time"], shortcut: nil),
            .init(title: "Analyze Position", oldMenu: "AI", newPath: ["Game", "AI", "Analyze Position"], shortcut: analyze),
            .init(title: "Host LAN Match", oldMenu: "Multiplayer", newPath: ["Game", "Multiplayer", "Host LAN Match"], shortcut: nil),
            .init(title: "Join with Code…", oldMenu: "Multiplayer", newPath: ["Game", "Multiplayer", "Join with Code…"], shortcut: joinCode),
            .init(title: "Share Invite…", oldMenu: "Multiplayer", newPath: ["Game", "Multiplayer", "Share Invite…"], shortcut: nil),
            .init(title: "Leave Match…", oldMenu: "Multiplayer", newPath: ["Game", "Multiplayer", "Leave Match…"], shortcut: nil),
            .init(title: "Open Replay Studio", oldMenu: "Replay", newPath: ["File", "Open Replay Studio"], shortcut: openReplay),
            .init(title: "Classics", oldMenu: "Replay", newPath: ["File", "Classics"], shortcut: nil),
            .init(title: "My Games", oldMenu: "Replay", newPath: ["File", "My Games"], shortcut: nil),
            .init(title: "Play", oldMenu: "Replay", newPath: ["Game", "Replay", "Play"], shortcut: playPause),
            .init(title: "Next Move", oldMenu: "Replay", newPath: ["Game", "Replay", "Next Move"], shortcut: nextMove),
            .init(title: "Previous Move", oldMenu: "Replay", newPath: ["Game", "Replay", "Previous Move"], shortcut: previousMove),
            .init(title: "Branch & Play From Here", oldMenu: "Replay", newPath: ["Game", "Replay", "Branch & Play From Here"], shortcut: branch),
            .init(title: "Copy Classic to My Games", oldMenu: "Replay", newPath: ["File", "Copy Classic to My Games"], shortcut: nil),
            .init(title: "Import PGN…", oldMenu: "Replay", newPath: ["File", "Import PGN…"], shortcut: importPGN),
            .init(title: "Export PGN…", oldMenu: "Replay", newPath: ["File", "Export PGN…"], shortcut: exportPGN),
            .init(title: "Fullscreen Board", oldMenu: "View", newPath: ["View", "Fullscreen Board"], shortcut: fullscreen),
            .init(title: "HUD Panels", oldMenu: "View", newPath: ["View", "HUD Panels"], shortcut: nil),
        ]
        for id in HUDPanelID.allCases {
            list.append(.init(title: id.title, oldMenu: "View", newPath: ["View", "HUD Panels", id.title], shortcut: id.key.map(hudPanel)))
        }
        list += [
            .init(title: "HUD Launcher", oldMenu: "View", newPath: ["View", "HUD Panels", "HUD Launcher"], shortcut: hudLauncher),
            .init(title: "HUD Layout", oldMenu: "View", newPath: ["View", "HUD Layout"], shortcut: nil),
        ]
        for preset in HUDPreset.allCases {
            list.append(.init(title: preset.title, oldMenu: "View", newPath: ["View", "HUD Layout", preset.title], shortcut: nil))
        }
        list += [
            .init(title: "Reset Layout", oldMenu: "View", newPath: ["View", "HUD Layout", "Reset Layout"], shortcut: resetLayout),
            .init(title: "Game Panel", oldMenu: "View", newPath: ["View", "Game Panel"], shortcut: nil),
            .init(title: "Evaluation Bar", oldMenu: "View", newPath: ["View", "Evaluation Bar"], shortcut: nil),
            .init(title: "Move List", oldMenu: "View", newPath: ["View", "Move List"], shortcut: nil),
            .init(title: "Mute Sounds", oldMenu: "View", newPath: ["View", "Mute Sounds"], shortcut: muteSounds),
        ]
        for section in ["Appearance…", "Pieces…", "Board…", "Camera…", "Audio…", "Highlights…", "HUD…"] {
            list.append(.init(title: section, oldMenu: "Settings", newPath: ["Gambora", "Settings Sections", section], shortcut: nil))
        }
        list.append(.init(title: "Settings…", oldMenu: "Settings", newPath: ["Gambora", "Settings…"], shortcut: settings))
        return list
    }()

    /// The standard Help menu item that SwiftUI provides. It is new in build 19.
    public static let helpItem = LegacyMenuCommand(title: "Gambora Help", oldMenu: "Help", newPath: ["Help", "Gambora Help"], shortcut: MenuShortcutSpec("?"))
}
