import XCTest
@testable import GamboraAI
@testable import GamboraCore
@testable import GamboraReplay

final class ReplayTests: XCTestCase {
    private var folder: URL!

    override func setUp() { folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func sampleGame() -> Game {
        var game = Game()
        for san in ["e4", "e5", "Nf3", "Nc6", "Bc4", "Nf6"] { game.play(san: san) }
        return game
    }

    func testSamplesAreLegalCompleteAndSmall() throws {
        XCTAssertGreaterThanOrEqual(SampleGames.all.count, 6)
        for sample in SampleGames.all {
            let game = try sample.game()
            XCTAssertGreaterThan(game.moves.count, 20)
            XCTAssertEqual(game.outcome?.score, sample.result)
            XCTAssertEqual(sample.analysis?.scores.count, game.positions.count, sample.title)
            XCTAssertLessThan(sample.byteCount, 8_000)
            XCTAssertTrue(sample.isSample)
        }
        XCTAssertGreaterThanOrEqual(Set(SampleGames.all.map(\.opening)).count, 5)
        XCTAssertTrue(SampleGames.all.contains { !($0.analysis?.marks.isEmpty ?? true) })
    }

    func testStoreSeedsSavesReloadsAndDeletes() throws {
        let store = try ArchiveStore(folder: folder)
        XCTAssertEqual(store.games.count, SampleGames.all.count)
        let saved = ArchivedGame(title: "Club AI", game: sampleGame(), white: "You", black: "Club AI", analysis: GameAnalysis(scores: [0, 20], marks: [1: .best]))
        try store.save(saved)
        let again = try ArchiveStore(folder: folder)
        let loaded = try XCTUnwrap(again.games.first { $0.id == saved.id })
        XCTAssertEqual(loaded.pgn, saved.pgn)
        XCTAssertEqual(loaded.analysis, saved.analysis)
        XCTAssertEqual(loaded.opening, "Italian Game")
        XCTAssertEqual(try loaded.game().moves, sampleGame().moves)
        for game in again.games { try again.delete(game.id) }
        XCTAssertTrue(try ArchiveStore(folder: folder).games.isEmpty, "deleted samples stay deleted")
    }

    func testDamagedFileIsSkipped() throws {
        let store = try ArchiveStore(folder: folder, seedSamples: false)
        try Data("{".utf8).write(to: folder.appending(path: "broken.json"))
        store.reload()
        XCTAssertTrue(store.games.isEmpty)
    }

    func testImport() throws {
        let game = try ArchivedGame(importing: "[White \"Mira Oduya\"]\n[Black \"Rowan Vale\"]\n\n1. d4 d5 2. c4 e6 1/2-1/2")
        XCTAssertEqual(game.title, "Mira Oduya – Rowan Vale")
        XCTAssertEqual(game.opening, "Queen's Gambit Declined")
        XCTAssertThrowsError(try ArchivedGame(importing: "1. e4 e4"))
    }

    func testTimelineScrubAndFrames() {
        var timeline = ReplayTimeline(game: sampleGame())
        XCTAssertNil(timeline.frame.move)
        timeline.scrub(to: 2.31)
        XCTAssertEqual(timeline.ply, 2)
        XCTAssertEqual(timeline.frame.move?.san, "Nf3")
        XCTAssertEqual(timeline.frame.progress, 0.5, accuracy: 0.01)
        XCTAssertEqual(timeline.currentMoveIndex, 2)
        timeline.scrub(to: 99)
        XCTAssertEqual(timeline.ply, 6)
        XCTAssertTrue(timeline.isAtEnd)
        timeline.scrub(to: 2.4)
        timeline.settle()
        XCTAssertEqual(timeline.value, 2)
        timeline.stepBack()
        XCTAssertEqual(timeline.ply, 1)
    }

    func testPlaybackSpeedAndStop() {
        for speed in ReplayTimeline.speeds {
            var timeline = ReplayTimeline(game: sampleGame())
            timeline.speed = speed
            timeline.togglePlay()
            var elapsed = 0.0
            while timeline.isPlaying, elapsed < 60 {
                timeline.tick(1 / 120)
                elapsed += 1 / 120
            }
            XCTAssertEqual(elapsed, 6 * ReplayTimeline.secondsPerMove / speed, accuracy: 0.05)
            XCTAssertTrue(timeline.isAtEnd)
            timeline.togglePlay()
            XCTAssertEqual(timeline.ply, 0, "play from the end starts over")
        }
    }

    func testStepForwardPlaysOneMove() {
        var timeline = ReplayTimeline(game: sampleGame(), ply: 2)
        timeline.stepForward()
        XCTAssertTrue(timeline.isMoving)
        for _ in 0..<300 { timeline.tick(1 / 60) }
        XCTAssertEqual(timeline.value, 3)
        XCTAssertFalse(timeline.isMoving)
    }

    func testBranchAndPlayFromHere() {
        var timeline = ReplayTimeline(game: sampleGame())
        timeline.scrub(to: 4.5)
        var branch = timeline.branch()
        XCTAssertEqual(branch.moves.map(\.san), ["e4", "e5", "Nf3", "Nc6"])
        XCTAssertTrue(branch.play(san: "Bb5"))
        XCTAssertEqual(timeline.game.moves.count, 6, "the archive is untouched")
    }
}
