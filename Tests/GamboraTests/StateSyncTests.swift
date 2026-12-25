import XCTest
@testable import GamboraAudio
@testable import GamboraCore
@testable import GamboraRenderer
@testable import GamboraReplay
@testable import GamboraUI

/// Every piece of the position stands on its square in the scene, whole and upright, and nothing else is there.
@MainActor
func checkScene(_ board: BoardController, _ position: Position, now: Double = .greatestFiniteMagnitude, _ name: String = "", file: StaticString = #filePath, line: UInt = #line) {
    let (scene, moving) = board.scene(now: now)
    var seen: [Square: Piece] = [:]
    for item in scene.pieces {
        guard let square = BoardGeometry.square(at: SIMD2(item.position.x, item.position.z)), seen[square] == nil else {
            return XCTFail("\(name): two pieces on one square, or one off the board", file: file, line: line)
        }
        seen[square] = item.piece
        if item != PieceInstance(piece: item.piece, position: BoardGeometry.centre(square)) { XCTFail("\(name): \(Squares.name(square)) is not at rest", file: file, line: line) }
    }
    XCTAssertFalse(moving, name, file: file, line: line)
    XCTAssertEqual(seen, Dictionary(uniqueKeysWithValues: position.pieces.map { ($0.square, $0.piece) }), name, file: file, line: line)
    XCTAssertEqual(board.position, position, name, file: file, line: line)
}

@MainActor
final class StateSyncTests: XCTestCase {
    private func model(quiet: Bool = true) throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let settings = AppSettings(defaults: nil)
        if !quiet { settings.values.audio.isOn = false }
        let model = AppModel(settings: settings, archive: try ArchiveStore(folder: folder, seedSamples: false), quiet: quiet)
        model.board.reducesMotion = false
        return model
    }

    private let special: [(name: String, fen: String, move: String)] = [
        ("capture", "4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1", "e4d5"), ("knight capture", "4k3/8/8/3p4/8/4N3/8/4K3 w - - 0 1", "e3d5"),
        ("castle short", "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "e1g1"), ("castle long", "r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1", "e8c8"),
        ("en passant", "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", "e5d6"), ("en passant, Black", "4k3/8/8/8/3pP3/8/8/4K3 b - e3 0 1", "d4e3"),
        ("promotion", "7k/P7/8/8/8/8/8/K7 w - - 0 1", "a7a8q"), ("promotion with capture", "1n5k/P7/8/8/8/8/8/K7 w - - 0 1", "a7b8n"),
        ("promotion, Black", "k7/8/8/8/8/8/p7/1N5K b - - 0 1", "a2b1r")
    ]

    func testAnimationsEndOnThePosition() {
        for item in special {
            let before = Position(fen: item.fen)!, move = before.move(uci: item.move)!, board = BoardController()
            board.reducesMotion = false
            board.show(before)
            checkScene(board, before, item.name)
            let seconds = board.animate(move, from: before), start = ProcessInfo.processInfo.systemUptime
            XCTAssertGreaterThan(seconds, 0.2)
            for step in 0..<20 {
                let shown = board.scene(now: start + seconds * Double(step) / 20)
                XCTAssertTrue(shown.moving, item.name)
                XCTAssertTrue(shown.scene.pieces.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite && $0.scale > 0 }, item.name)
            }
            // The camera may turn in the middle of a move.
            board.flip()
            board.select(.overhead, animated: false)
            checkScene(board, before.making(move), item.name)
        }
    }

    func testAnInterruptedMoveLeavesNothingBehind() {
        for item in special {
            let before = Position(fen: item.fen)!, move = before.move(uci: item.move)!, board = BoardController()
            board.reducesMotion = false
            board.show(before)
            board.animate(move, from: before)
            board.show(before)
            checkScene(board, before, now: 0, "\(item.name) taken back in flight")
            // The answer comes before the first move has landed.
            board.animate(move, from: before)
            let middle = before.making(move)
            guard let answer = middle.legalMoves().first else { continue }
            board.animate(answer, from: middle)
            checkScene(board, middle.making(answer), "\(item.name) and a quick answer")
        }
    }

    func testUndoOfEverySpecialMove() throws {
        let model = try model()
        for item in special {
            let before = Position(fen: item.fen)!
            model.stage(game: Game(start: before), opponent: .local)
            model.play(before.move(uci: item.move)!)
            checkScene(model.board, before.making(before.move(uci: item.move)!), item.name)
            model.undo()
            XCTAssertEqual(model.game.position, before, item.name)
            checkScene(model.board, before, "\(item.name) taken back")
        }
    }

    func testUndoOfMateFlipCameraAndRematch() throws {
        let model = try model()
        model.start(opponent: .local, side: .white, minutes: 5)
        for san in ["f3", "e5", "g4", "Qh4#"] { model.play(model.game.position.move(san: san)!) }
        XCTAssertTrue(model.showsResult)
        checkScene(model.board, model.game.position, "mate")
        model.undo()
        XCTAssertFalse(model.showsResult)
        XCTAssertNil(model.game.outcome)
        XCTAssertTrue(model.isPlayersTurn)
        checkScene(model.board, model.game.position, "mate taken back")
        XCTAssertEqual(model.game.position.piece(at: Squares.parse("d8")!), Piece(.black, .queen))
        model.play(model.game.position.move(san: "d5")!)
        for preset in CameraPreset.allCases {
            model.board.select(preset, animated: false)
            checkScene(model.board, model.game.position, preset.title)
            model.board.flip()
            checkScene(model.board, model.game.position, "\(preset.title) flipped")
        }
        model.start(opponent: .local, side: .white, minutes: 5)
        checkScene(model.board, .start, "rematch")
        XCTAssertTrue(model.game.moves.isEmpty)
        XCTAssertNil(model.selection)
        XCTAssertEqual(model.clocks?.white, 300)
        XCTAssertEqual(model.clocks?.black, 300)
        XCTAssertTrue(model.board.marks.isEmpty)
    }

    /// The same with real animations and background work, played as fast as it goes.
    func testRapidPlayWithAnimations() async throws {
        let model = try model(quiet: false)
        for _ in 0..<3 {
            model.start(opponent: .local, side: .white, minutes: 5)
            for san in ["e4", "d5", "exd5", "c6", "dxc6", "Nf6", "cxb7", "Bd7", "bxa8=N", "e5", "Nf3", "Bc5", "Bc4", "O-O", "O-O"] {
                model.play(try XCTUnwrap(model.game.position.move(san: san), san))
                if san == "bxa8=N" || san == "O-O" {
                    let after = model.game.position
                    model.undo()
                    checkScene(model.board, model.game.position, "\(san) taken back")
                    model.play(model.game.position.move(san: san)!)
                    XCTAssertEqual(model.game.position, after)
                }
                checkScene(model.board, model.game.position, san)
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        checkScene(model.board, model.game.position, "at rest")
        model.start(opponent: .local, side: .white, minutes: 0)
    }

    // MARK: Promotion picker

    func testPromotionPickerNeverStalls() throws {
        let model = try model(), a7 = Squares.parse("a7")!, before = Position(fen: "1n5k/P7/8/8/8/8/8/K7 w - - 0 1")!
        for target in [56, 57] {
            for kind in [PieceKind.queen, .rook, .bishop, .knight] {
                model.stage(game: Game(start: before), opponent: .local, selection: a7)
                var hit = OrbitCamera.Hit()
                hit.board = target
                model.click(hit)
                XCTAssertEqual(model.promotionChoices.count, 4)
                checkScene(model.board, before, "nothing moves while the player chooses")
                model.click(hit)
                XCTAssertEqual(model.promotionChoices.count, 4, "clicks on the board wait")
                model.cancelPromotion()
                XCTAssertTrue(model.isPlayersTurn)
                checkScene(model.board, before)
                model.select(a7)
                model.click(hit)
                model.choosePromotion(kind)
                XCTAssertTrue(model.promotionChoices.isEmpty)
                checkScene(model.board, model.game.position, "\(kind)")
                XCTAssertEqual(model.game.position.piece(at: target), Piece(.white, kind))
                model.undo()
                checkScene(model.board, before, "\(kind) taken back")
                XCTAssertTrue(model.isPlayersTurn)
            }
        }
        // Undo while the picker is open closes it.
        model.stage(game: { var game = Game(start: Position(fen: "7k/8/P7/8/8/8/8/K7 w - - 0 1")!); game.play(uci: "a6a7"); game.play(uci: "h8h7"); return game }(), opponent: .local, selection: a7)
        var hit = OrbitCamera.Hit()
        hit.board = 56
        model.click(hit)
        XCTAssertFalse(model.promotionChoices.isEmpty)
        model.undo()
        XCTAssertTrue(model.promotionChoices.isEmpty)
        checkScene(model.board, model.game.position)
    }

    // MARK: Clock

    func testFlagFallEndsTheGameCleanly() throws {
        let model = try model()
        var heard: [SoundEvent] = []
        model.sound.onSound = { heard.append($0.event) }
        model.start(opponent: .local, side: .white, minutes: 1)
        model.play(model.game.position.move(san: "e4")!)
        heard = []
        var now = Date()
        model.tickClock(now: now)
        for _ in 0..<400 {
            now += 0.2
            model.tickClock(now: now)
        }
        XCTAssertEqual(model.game.outcome, GameOutcome(winner: .white, reason: .timeout))
        XCTAssertEqual(model.clocks?.black, 0)
        XCTAssertTrue(model.showsResult)
        let ticks = heard.filter { $0 == .tick }.count
        XCTAssertTrue((9...10).contains(ticks), "\(ticks)")
        XCTAssertEqual(heard.filter { $0 != .tick }, [.checkmate], "one ending, once")
        XCTAssertFalse(model.isPlayersTurn)
        XCTAssertFalse(model.canUndo, "no time is left to play on with")
        model.undo()
        XCTAssertEqual(model.game.outcome?.reason, .timeout)
        // The flag may fall while the promotion picker is open.
        model.stage(game: { var game = Game(start: Position(fen: "7k/7p/P7/8/8/8/8/K7 w - - 0 1")!); game.play(uci: "a6a7"); game.play(uci: "h7h6"); return game }(),
                    opponent: .local, selection: 48, clocks: (3, 60))
        var hit = OrbitCamera.Hit()
        hit.board = 56
        model.click(hit)
        XCTAssertEqual(model.promotionChoices.count, 4)
        model.tickClock(now: Date().addingTimeInterval(9))
        XCTAssertTrue(model.promotionChoices.isEmpty)
        XCTAssertEqual(model.game.outcome, GameOutcome(winner: .black, reason: .timeout))
        checkScene(model.board, model.game.position)
        model.start(opponent: .local, side: .white, minutes: 1)
        XCTAssertNil(model.game.outcome)
        XCTAssertFalse(model.showsResult)
        XCTAssertEqual(model.clocks?.white, 60)
        XCTAssertTrue(model.isPlayersTurn)
    }
}
