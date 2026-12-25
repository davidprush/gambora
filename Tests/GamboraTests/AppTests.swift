import AppKit
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraRenderer
import GamboraReplay
import SwiftUI
import XCTest
@testable import GamboraUI

@MainActor
final class AppTests: XCTestCase {
    private func model() throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return AppModel(settings: AppSettings(defaults: nil), archive: try ArchiveStore(folder: folder), quiet: true)
    }

    private func hit(_ name: String, piece: Bool = false) -> OrbitCamera.Hit {
        var hit = OrbitCamera.Hit()
        hit.board = Squares.parse(name)
        if piece { hit.piece = hit.board }
        return hit
    }

    private func play(_ model: AppModel, _ line: String) {
        for san in line.split(separator: " ") { model.play(model.game.position.move(san: String(san))!) }
    }

    func testClicksSelectMarkAndMove() throws {
        let model = try model()
        model.start(opponent: .local, side: .white, minutes: 0)
        model.click(hit("g1", piece: true))
        XCTAssertEqual(model.selection, Squares.parse("g1"))
        XCTAssertEqual(model.board.marks[Squares.parse("f3")!], .move)
        model.click(hit("f3"))
        XCTAssertEqual(model.game.moves.map(\.san), ["Nf3"])
        XCTAssertNil(model.selection)
        model.click(hit("e5"))
        XCTAssertNil(model.selection)
        model.click(hit("d2", piece: true))
        XCTAssertNil(model.selection, "It is Black's turn")
        model.undo()
        XCTAssertTrue(model.game.moves.isEmpty)
    }

    func testMarksFollowTheHighlightSettings() throws {
        let model = try model()
        model.stage(game: Game(start: Position(fen: "4k3/8/8/8/8/8/4r3/4K3 w - - 0 1")!), opponent: .local, selection: Squares.parse("e1"))
        XCTAssertEqual(model.board.marks[Squares.parse("e2")!], .capture)
        XCTAssertTrue(model.board.marks[Squares.parse("e1")!]!.contains(.check))
        model.settings.values.legalMoves = false
        model.settings.values.checkGlow = false
        model.refreshMarks()
        XCTAssertNil(model.board.marks[Squares.parse("e2")!])
        XCTAssertEqual(model.board.marks[Squares.parse("e1")!], .selected)
    }

    func testPromotionPickerOffersQueenFirst() throws {
        let model = try model()
        model.stage(game: Game(start: Position(fen: "7k/P7/8/8/8/8/8/K7 w - - 0 1")!), opponent: .local, selection: Squares.parse("a7"))
        model.click(hit("a8"))
        XCTAssertEqual(model.promotionChoices.map(\.promotion), [.queen, .rook, .bishop, .knight])
        XCTAssertFalse(model.isPlayersTurn)
        model.cancelPromotion()
        XCTAssertTrue(model.game.moves.isEmpty)
        model.select(Squares.parse("a7"))
        model.click(hit("a8"))
        model.choosePromotion(.knight)
        XCTAssertEqual(model.game.moves.last?.san, "a8=N")
    }

    func testFinishedGameIsSavedAndReplayed() throws {
        let model = try model()
        let before = model.replay.games.count
        XCTAssertGreaterThanOrEqual(before, 6)
        model.start(opponent: .local, side: .white, minutes: 0)
        play(model, "f3 e5 g4 Qh4#")
        XCTAssertTrue(model.showsResult)
        XCTAssertEqual(model.status, "Black wins · Checkmate")
        XCTAssertEqual(model.replay.games.count, before + 1)
        model.openInReplay()
        XCTAssertEqual(model.tab, .replay)
        XCTAssertEqual(model.replay.timeline.count, 4)
        // Branch from the middle: the position goes to the board and the side to move is the player's.
        model.replay.jump(to: 3)
        model.replay.branch()
        XCTAssertEqual(model.tab, .play)
        XCTAssertEqual(model.game.moves.count, 3)
        XCTAssertEqual(model.side, .black)
        XCTAssertTrue(model.isPlayersTurn)
    }

    func testUndoAgainstTheComputerReturnsToThePlayer() throws {
        let model = try model()
        var game = Game()
        for san in ["e4", "e5", "Nf3", "Nc6"] { game.play(san: san) }
        model.stage(game: game)
        model.undo()
        XCTAssertEqual(model.game.moves.count, 2)
        XCTAssertTrue(model.isPlayersTurn)
    }

    func testClockRunsForTheMoverAndFlags() throws {
        let model = try model()
        model.start(opponent: .local, side: .white, minutes: 5)
        XCTAssertEqual(model.clocks?.white, 300)
        let now = Date()
        model.tickClock(now: now)
        XCTAssertEqual(model.clocks?.white, 300, "The clock waits for the first move")
        play(model, "e4")
        model.tickClock(now: now.addingTimeInterval(60))
        XCTAssertEqual(model.clocks?.white, 300)
        XCTAssertEqual(model.clocks!.black, 240, accuracy: 1)
        model.tickClock(now: now.addingTimeInterval(400))
        XCTAssertEqual(model.game.outcome?.winner, .white)
        XCTAssertEqual(model.game.outcome?.reason, .timeout)
    }

    func testInviteLinkFillsTheCodeAndKeepsTheGame() throws {
        let model = try model()
        model.start(opponent: .local, side: .white, minutes: 0)
        play(model, "e4")
        model.open(URL(string: "gambora://join/GMB-4829")!)
        XCTAssertEqual(model.tab, .lan)
        XCTAssertEqual(MatchCode(model.joinText)?.description, "GMB-4829")
        XCTAssertEqual(model.game.moves.count, 1)
        model.joinText = ""
        model.open(URL(string: "gambora://join/not-a-code")!)
        XCTAssertEqual(model.joinText, "")
        XCTAssertNotNil(model.notice)
        model.lan.leave()
    }

    /// Two complete app models play over TLS on this Mac: host, join, board orientation, moves, undo by agreement, and the result.
    func testTwoAppsPlayAMatch() async throws {
        let host = try model(), guest = try model()
        host.settings.values.playerName = "Rowan"
        guest.settings.values.playerName = "Mira"
        host.hostMatch(side: .white, minutes: 10)
        let code = try XCTUnwrap(host.lan.code)
        guest.joinText = code.link.absoluteString
        guest.joinMatch()
        try await wait("connect") { host.opponent == .lan && guest.opponent == .lan }
        XCTAssertEqual(host.side, .white)
        XCTAssertEqual(guest.side, .black)
        XCTAssertFalse(host.board.blackAtBottom)
        XCTAssertTrue(guest.board.blackAtBottom)
        XCTAssertEqual(guest.name(of: .white), "Rowan · White")
        guest.play(guest.game.position.move(san: "e4")!)
        XCTAssertTrue(guest.game.moves.isEmpty, "The guest cannot move for White")
        host.play(host.game.position.move(san: "e4")!)
        try await wait("first move") { guest.game.moves.count == 1 }
        guest.play(guest.game.position.move(san: "e5")!)
        try await wait("reply") { host.game.moves.count == 2 }
        host.undo()
        try await wait("undo request") { guest.lan.engine?.pendingUndo != nil }
        guest.answerUndo(true)
        try await wait("undo") { host.game.moves.isEmpty && guest.game.moves.isEmpty }
        host.play(host.game.position.move(san: "d4")!)
        try await wait("new move") { guest.game.moves.map(\.san) == ["d4"] }
        guest.resign()
        try await wait("result") { host.game.outcome?.winner == .white && guest.game.outcome?.winner == .white }
        host.leaveMatch()
        guest.leaveMatch()
    }

    private func wait(_ what: String, seconds: Double = 12, _ done: @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { throw NSError(domain: "Timed out: " + what, code: 1) }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    // MARK: Settings and windows

    func testPreferencesSurviveARestart() throws {
        let name = "gambora-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let first = AppSettings(defaults: defaults)
        XCTAssertEqual(first.values.theme, .system)
        first.values.theme = .light
        first.values.pieces = .crystal
        first.values.tier = .apex
        first.values.volume = 0.25
        XCTAssertEqual(AppSettings(defaults: defaults).values, first.values)
        // Settings written by a newer or older version keep what is known.
        let partial = try JSONDecoder().decode(Preferences.self, from: Data(#"{"theme":"dark","unknown":1}"#.utf8))
        XCTAssertEqual(partial.theme, .dark)
        XCTAssertEqual(partial.clockMinutes, Preferences().clockMinutes)
    }

    func testEveryTabDrawsInBothThemes() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        try RendererStore.shared.loadNow()
        for theme in [ThemeMode.light, .dark] {
            let model = try model()
            model.settings.values.theme = theme
            for tab in AppTab.allCases {
                model.tab = tab
                let brightness = try draw(RootView(model: model), theme, CGSize(width: 1100, height: 720))
                XCTAssertTrue(theme == .light ? brightness > 0.6 : brightness < 0.4, "\(tab) in \(theme): \(brightness)")
            }
            for section in SettingsSection.allCases {
                model.settingsSection = section
                let brightness = try draw(SettingsView(model: model), theme, CGSize(width: 720, height: 540))
                XCTAssertTrue(theme == .light ? brightness > 0.6 : brightness < 0.4, "\(section) in \(theme): \(brightness)")
            }
        }
    }

    /// Mean brightness of a view, from 0 to 1.
    private func draw<Content: View>(_ view: Content, _ theme: ThemeMode, _ size: CGSize) throws -> Double {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: 0), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.environment(\.stillBoard, true).frame(width: size.width, height: size.height))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.close()
        var sum = 0.0, count = 0.0
        for x in stride(from: 4, to: rep.pixelsWide, by: 23) {
            for y in stride(from: 4, to: rep.pixelsHigh, by: 19) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                sum += (color.redComponent + color.greenComponent + color.blueComponent) / 3
                count += 1
            }
        }
        return sum / count
    }
}
