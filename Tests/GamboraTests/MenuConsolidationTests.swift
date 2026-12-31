import GamboraRenderer
import XCTest
@testable import GamboraUI

final class MenuConsolidationTests: XCTestCase {
    func testTopLevelMenusAreExactlyTheSevenTargetMenus() {
        XCTAssertEqual(GamboraMenuSpec.topLevel, ["Gambora", "File", "Edit", "View", "Game", "Window", "Help"])
    }

    func testEveryLegacyCommandMovesUnderTheSevenMenus() {
        let allowed = Set(GamboraMenuSpec.topLevel)
        XCTAssertGreaterThan(GamboraMenuSpec.legacyCommands.count, 50)
        for command in GamboraMenuSpec.legacyCommands {
            XCTAssertTrue(allowed.contains(command.newPath[0]), "\(command.title) landed in \(command.newPath)")
            XCTAssertEqual(command.newPath.last, command.title == "Settings…" ? "Settings…" : command.title, command.title)
        }
    }

    func testOldLocationToNewLocationMap() {
        func path(_ title: String, old: String) -> [String]? {
            GamboraMenuSpec.legacyCommands.first { $0.title == title && $0.oldMenu == old }?.newPath
        }
        XCTAssertEqual(path("New Game…", old: "Game"), ["File", "New Game…"])
        XCTAssertEqual(path("Undo Move", old: "Game"), ["Edit", "Undo Move"])
        XCTAssertEqual(path("Enter Move…", old: "Game"), ["Edit", "Enter Move…"])
        XCTAssertEqual(path("Copy Position (FEN)", old: "Game"), ["Edit", "Copy Position (FEN)"])
        XCTAssertEqual(path("Resign…", old: "Game"), ["Game", "Resign…"])
        XCTAssertEqual(path("Offer Draw", old: "Game"), ["Game", "Offer Draw"])
        XCTAssertEqual(path("Hint", old: "Game"), ["Game", "Hint"])
        XCTAssertEqual(path("Flip Board", old: "Board"), ["View", "Flip Board"])
        XCTAssertEqual(path("Coordinates", old: "Board"), ["View", "Coordinates"])
        XCTAssertEqual(path("Piece Set", old: "Board"), ["View", "Piece Set"])
        XCTAssertEqual(path("Board Material", old: "Board"), ["View", "Board Material"])
        XCTAssertEqual(path("White View", old: "Camera"), ["View", "Camera", "White View"])
        XCTAssertEqual(path("Reset View", old: "Camera"), ["View", "Camera", "Reset View"])
        XCTAssertEqual(path("Analyze Position", old: "AI"), ["Game", "AI", "Analyze Position"])
        XCTAssertEqual(path("Join with Code…", old: "Multiplayer"), ["Game", "Multiplayer", "Join with Code…"])
        XCTAssertEqual(path("Import PGN…", old: "Replay"), ["File", "Import PGN…"])
        XCTAssertEqual(path("Export PGN…", old: "Replay"), ["File", "Export PGN…"])
        XCTAssertEqual(path("Open Replay Studio", old: "Replay"), ["File", "Open Replay Studio"])
        XCTAssertEqual(path("Play", old: "Replay"), ["Game", "Replay", "Play"])
        XCTAssertEqual(path("Next Move", old: "Replay"), ["Game", "Replay", "Next Move"])
        XCTAssertEqual(path("Appearance…", old: "Settings"), ["Gambora", "Settings Sections", "Appearance…"])
        XCTAssertEqual(path("Settings…", old: "Settings"), ["Gambora", "Settings…"])
        XCTAssertEqual(path("Fullscreen Board", old: "View"), ["View", "Fullscreen Board"])
    }

    func testShortcutsAreUnchangedFromBuild17() {
        let expected: [String: String] = [
            "New Game…": "⌘N",
            "Undo Move": "⌘U",
            "Enter Move…": "⌘K",
            "Hint": "⌘⇧H",
            "Flip Board": "⌘⇧F",
            "Zoom In": "⌘+",
            "Zoom Out": "⌘-",
            "Reset View": "⌘0",
            "Analyze Position": "⌘⇧A",
            "Join with Code…": "⌘J",
            "Open Replay Studio": "⌘R",
            "Play": "⌘P",
            "Next Move": "⌘→",
            "Previous Move": "⌘←",
            "Branch & Play From Here": "⌘B",
            "Import PGN…": "⌘O",
            "Export PGN…": "⌘E",
            "Fullscreen Board": "F",
            "HUD Launcher": "⌘⌥L",
            "Reset Layout": "⌘⌥0",
            "Mute Sounds": "⌘⇧M",
            "Settings…": "⌘,",
            "White View": "1",
            "Black View": "2",
            "Overhead Tactical View": "3",
            "Low Cinematic View": "4",
            "Free Orbit View": "5",
        ]
        for (title, shortcut) in expected {
            let found = GamboraMenuSpec.legacyCommands.first { $0.title == title }
            XCTAssertEqual(found?.shortcut?.description, shortcut, title)
        }
        let hud = GamboraMenuSpec.legacyCommands.filter { $0.newPath.count == 3 && $0.newPath[1] == "HUD Panels" && $0.title != "HUD Launcher" }
        XCTAssertEqual(hud.compactMap { $0.shortcut?.description }, ["⌘⌥1", "⌘⌥2", "⌘⌥3", "⌘⌥4", "⌘⌥5", "⌘⌥6", "⌘⌥7", "⌘⌥8", "⌘⌥9"])
    }

    func testHelpMenuContainsStandardGamboraHelp() throws {
        let help = GamboraMenuSpec.helpItem
        XCTAssertEqual(help.title, "Gambora Help")
        XCTAssertEqual(help.newPath, ["Help", "Gambora Help"])
        XCTAssertEqual(help.shortcut, MenuShortcutSpec("?"))
        XCTAssertEqual(help.shortcut?.description, "⌘?")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/GamboraUI/Commands.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains("CommandGroup(replacing: .help)"))
    }

    func testNoDuplicateKeyEquivalents() {
        var seen: [String: String] = [:]
        for command in GamboraMenuSpec.legacyCommands + [GamboraMenuSpec.helpItem] {
            guard let shortcut = command.shortcut else { continue }
            if let other = seen[shortcut.description] {
                XCTFail("\(shortcut) is used by both \(other) and \(command.title)")
            }
            seen[shortcut.description] = command.title
        }
        for legacy in GamboraMenuSpec.legacyCommands {
            guard let shortcut = legacy.shortcut else { continue }
            let equivalent = (shortcut.key == "?" && shortcut.command && !shortcut.option)
                || (shortcut.key == "/" && shortcut.command && shortcut.shift && !shortcut.option)
            XCTAssertFalse(equivalent, "Help (⌘?) collides with \(legacy.title)")
        }
        // System items that stay: Settings ⌘,, Close ⌘W, Hide ⌘H, Quit ⌘Q, Minimize ⌘M, Cut/Copy/Paste/Select All.
        for system in ["⌘W", "⌘H", "⌘Q", "⌘M", "⌘X", "⌘C", "⌘V", "⌘A", "⌘Z"] {
            XCTAssertNil(seen[system], "\(system) collides with a system shortcut")
        }
    }

    func testCommandsSourceUsesTheConsolidatedMenus() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/GamboraUI/Commands.swift"), encoding: .utf8)
        for removed in ["CommandMenu(\"Board\")", "CommandMenu(\"Camera\")", "CommandMenu(\"AI\")", "CommandMenu(\"Multiplayer\")", "CommandMenu(\"Replay\")", "CommandMenu(\"Settings\")"] {
            XCTAssertFalse(source.contains(removed), removed)
        }
        XCTAssertTrue(source.contains("CommandMenu(\"Game\")"))
        XCTAssertTrue(source.contains("CommandGroup(replacing: .newItem)"))
        XCTAssertTrue(source.contains("Menu(\"Camera\")"))
        XCTAssertTrue(source.contains("Menu(\"AI\")"))
        XCTAssertTrue(source.contains("Menu(\"Multiplayer\")"))
        XCTAssertTrue(source.contains("Menu(\"Replay\")"))
        XCTAssertFalse(source.contains("keyboardShortcut("), "shortcuts must come from GamboraMenuSpec")
    }
}
