import XCTest
@testable import GamboraCore
@testable import GamboraReplay
@testable import GamboraUI

@MainActor
final class ClassicsTests: XCTestCase {
    /// Half-moves, result, last move and ending of each game, written down here apart from the bundled files.
    private let record: [(year: String, plies: Int, result: String, last: String, ending: GameEnd)] = [
        ("1851", 45, "1-0", "Be7#", .checkmate), ("1852", 47, "1-0", "Bxe7#", .checkmate), ("1858", 33, "1-0", "Rd8#", .checkmate),
        ("1889", 75, "1-0", "Qxd3", .resignation), ("1895", 49, "1-0", "Rxh7+", .timeout), ("1907", 50, "0-1", "Rh3", .resignation),
        ("1918", 71, "1-0", "Bxf7+", .resignation), ("1925", 84, "0-1", "Nd4", .resignation), ("1938", 81, "1-0", "Kh5", .resignation),
        ("1956", 82, "0-1", "Rc2#", .checkmate), ("1960", 92, "0-1", "Kd4", .resignation), ("1972", 81, "1-0", "Qf4", .resignation),
        ("1985", 80, "0-1", "Re1+", .resignation), ("1997", 37, "1-0", "c4", .resignation), ("1999", 87, "1-0", "Qa7", .resignation),
        ("2013", 46, "0-1", "Be3", .resignation), ("2016", 99, "1-0", "Qh6+", .resignation), ("2023", 136, "0-1", "Bxf4", .resignation)
    ]

    func testEveryMoveOfEveryClassicIsLegal() throws {
        XCTAssertEqual(ClassicGames.all.count, 18)
        var plies = 0
        for (classic, known) in zip(ClassicGames.all, record) {
            // The movetext itself, one token after the other, through the legal move generator.
            let movetext = classic.pgn.split(separator: "\n").filter { !$0.hasPrefix("[") }.joined(separator: " ")
            var game = Game()
            for token in movetext.split(whereSeparator: \.isWhitespace) where !token.hasSuffix(".") && token != "1-0" && token != "0-1" {
                let san = String(token.split(separator: ".").last!), before = game.position
                let move = try XCTUnwrap(before.move(san: san), "\(classic.name): \(san) after \(game.moves.count)")
                XCTAssertTrue(before.legalMoves().contains(move))
                XCTAssertTrue(game.play(move, adjudicates: false))
                XCTAssertEqual(game.moves.last?.san, san, classic.name)
            }
            plies += game.moves.count
            XCTAssertEqual(game.moves.count, known.plies, classic.name)
            XCTAssertEqual(classic.plyCount, known.plies, classic.name)
            XCTAssertEqual(game.moves.last?.san, known.last, classic.name)
            XCTAssertEqual(classic.year, known.year)
            XCTAssertEqual(classic.result, known.result, classic.name)
            XCTAssertTrue(movetext.hasSuffix(known.result), classic.name)
            XCTAssertEqual(game.outcome?.reason == .checkmate, known.ending == .checkmate, classic.name)
            let full = try classic.game()
            XCTAssertEqual(full.moves, game.moves)
            XCTAssertEqual(full.outcome, GameOutcome(winner: known.result == "1-0" ? .white : .black, reason: known.ending), classic.name)
        }
        XCTAssertEqual(plies, record.reduce(0) { $0 + $1.plies })
    }

    func testTurningPointsAndTextsAreComplete() throws {
        for classic in ClassicGames.all {
            let game = try classic.game()
            XCTAssertTrue((2...4).contains(classic.moments.count), classic.name)
            XCTAssertEqual(classic.moments.map(\.ply), Set(classic.moments.map(\.ply)).sorted(), classic.name)
            for moment in classic.moments {
                XCTAssertTrue((1...classic.plyCount).contains(moment.ply))
                XCTAssertEqual(game.moves[moment.ply - 1].san, moment.san, "\(classic.name) \(moment.ply)")
                XCTAssertFalse(moment.title.isEmpty || moment.note.isEmpty)
            }
            let sentences = classic.story.split(separator: ".").filter { $0.contains(where: \.isLetter) }.count
            XCTAssertTrue((2...4).contains(sentences), "\(classic.name): \(sentences)")
            for text in [classic.white, classic.black, classic.event, classic.place, classic.opening, classic.eco] { XCTAssertFalse(text.isEmpty, classic.name) }
            XCTAssertFalse(classic.themes.isEmpty)
        }
        XCTAssertEqual(Set(ClassicGames.all.map(\.id)).count, 18)
    }

    func testSearchFindsNamesYearsAndOpenings() {
        func found(_ text: String) -> [String] { ClassicGames.all.filter { $0.matches(text) }.map(\.year) }
        XCTAssertEqual(found("reti"), ["1925"])
        XCTAssertEqual(found("KASPAROV 1999"), ["1999"])
        XCTAssertEqual(found("").count, 18)
        XCTAssertTrue(found("no such game").isEmpty)
    }

    private func model() throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return AppModel(settings: AppSettings(defaults: nil), archive: try ArchiveStore(folder: folder, seedSamples: false), quiet: true)
    }

    func testClassicsAreThereOnAFreshInstall() throws {
        let replay = try model().replay
        XCTAssertTrue(replay.games.isEmpty)
        XCTAssertEqual(replay.collection, .classics)
        XCTAssertEqual(replay.shownClassics.count, 18)
        XCTAssertEqual(replay.classic?.name, "The Immortal Game")
        XCTAssertEqual(replay.timeline.count, 45)
        replay.show(.mine)
        XCTAssertNil(replay.current)
        XCTAssertEqual(replay.timeline.count, 0)
        replay.show(.classics)
        XCTAssertEqual(replay.classic?.year, "1851")
        for era in ClassicEra.allCases {
            replay.era = era
            XCTAssertFalse(replay.shownClassics.isEmpty)
            XCTAssertTrue(replay.shownClassics.allSatisfy { $0.era == era })
        }
        replay.era = nil
        for theme in ClassicTheme.allCases {
            replay.theme = theme
            XCTAssertFalse(replay.shownClassics.isEmpty)
        }
    }

    func testTurningPointsJumpAndClassicsStayReadOnly() throws {
        let model = try model(), replay = model.replay, classic = replay.classics[14]
        replay.open(classic.id)
        for moment in classic.moments {
            replay.jump(to: moment.ply)
            XCTAssertEqual(replay.timeline.ply, moment.ply)
            XCTAssertEqual(replay.moment, moment)
            XCTAssertEqual(replay.board.position, replay.timeline.game.positions[moment.ply])
        }
        replay.delete(classic.id)
        XCTAssertEqual(replay.classic, classic)
        XCTAssertEqual(replay.classics.count, 18)
        // A copy belongs to the player and can be deleted.
        replay.jump(to: 47)
        replay.copyToMyGames()
        XCTAssertEqual(replay.collection, .mine)
        XCTAssertEqual(replay.games.count, 1)
        XCTAssertNotEqual(replay.games[0].id, classic.id)
        XCTAssertEqual(replay.timeline.ply, 47)
        XCTAssertEqual(try replay.games[0].game().moves, try classic.game().moves)
        replay.delete(replay.games[0].id)
        XCTAssertTrue(replay.games.isEmpty)
        // Playing on from a classic leaves it as it is.
        replay.open(classic.id, ply: 46)
        replay.branch()
        XCTAssertEqual(model.tab, .play)
        XCTAssertEqual(model.game.moves.count, 46)
        XCTAssertEqual(replay.classic?.plyCount, 87)
    }

    func testReplayStepsAreHeard() throws {
        let model = try model(), replay = model.replay
        var heard = 0
        model.sound.onSound = { _ in heard += 1 }
        replay.jump(to: 1)
        XCTAssertEqual(heard, 1)
        model.settings.values.audio.cues.isOn = false
        for ply in 2...20 { replay.jump(to: ply) }
        XCTAssertEqual(heard, 1)
    }
}
