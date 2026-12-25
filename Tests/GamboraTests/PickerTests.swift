import simd
import XCTest
@testable import GamboraAI
@testable import GamboraAudio
@testable import GamboraCore
@testable import GamboraRenderer
@testable import GamboraReplay
@testable import GamboraUI

/// Clicks and hovers at points of the view, through the same calls that the mouse makes.
@MainActor
final class PickerTests: XCTestCase {
    private let size = CGSize(width: 1180, height: 760)

    private func model() throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return AppModel(settings: AppSettings(defaults: nil), archive: try ArchiveStore(folder: folder, seedSamples: false), quiet: true)
    }

    private struct View { let name: String, camera: OrbitCamera }

    /// The presets from one side, and cameras turned, tilted and zoomed by hand.
    private func views(black: Bool) -> [View] {
        var all = [View(name: "classic", camera: OrbitCamera(preset: black ? .black : .white))]
        for preset in [CameraPreset.cinematic, .overhead, .free] { all.append(View(name: preset.title, camera: OrbitCamera(preset: preset, blackAtBottom: black))) }
        for (dx, dy, zoom) in [(120, -70, 1), (-160, -40, 1.5), (60, 60, 0.7), (-30, -95, 1.2)] as [(Float, Float, Float)] {
            var camera = OrbitCamera(preset: black ? .black : .white)
            camera.orbit(dx: dx, dy: dy)
            camera.zoom(by: zoom)
            for _ in 0..<900 { camera.update(1 / 60) }
            all.append(View(name: "tilted \(dx) \(dy) \(zoom)", camera: camera))
        }
        return all
    }

    private func centre(_ square: Square, _ model: AppModel) -> CGPoint { model.board.place(BoardGeometry.centre(square), in: size)! }

    /// A point where the player sees this piece, if any part of it shows.
    private func visiblePoint(_ square: Square, _ model: AppModel) -> CGPoint? {
        let shape = PieceMeshes.size(model.game.position.piece(at: square)!.kind), yaw = model.board.camera.yaw
        let across = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        for height in stride(from: Float(0.95), through: 0.02, by: -0.08) {
            for side in [0, 0.35, -0.35, 0.55, -0.55, 0.9, -0.9] as [Float] {
                let point = BoardGeometry.centre(square) + SIMD3(0, shape.height * height, 0) + across * side * shape.radius
                if let place = model.board.place(point, in: size), model.board.pick(place, in: size).piece == square { return place }
            }
        }
        return nil
    }

    private func hover(_ point: CGPoint, _ model: AppModel) -> Square? {
        model.board.pointer = (point, size)
        return model.board.hovered
    }

    // MARK: The reported bug

    func testBishopReachesF3BehindThePawnOnF2() throws {
        let model = try model(), e4 = Squares.parse("e4")!, f3 = Squares.parse("f3")!, f2 = Squares.parse("f2")!
        let position = Position(fen: "rnbqkb1r/ppp1pppp/5n2/8/4B3/8/PPPP1PPP/RNBQK1NR w KQkq - 0 1")!
        var hidden = 0
        for view in views(black: false) {
            model.stage(game: Game(start: position), opponent: .local)
            model.board.camera = view.camera
            model.board.click(at: try XCTUnwrap(visiblePoint(e4, model), view.name), in: size)
            XCTAssertEqual(model.selection, e4, view.name)
            let point = centre(f3, model)
            if model.board.pick(point, in: size).piece == f2 { hidden += 1 }
            XCTAssertEqual(hover(point, model), f3, view.name)
            model.board.click(at: point, in: size)
            XCTAssertEqual(model.game.moves.map(\.san), ["Bf3"], view.name)
            XCTAssertNil(model.selection)
        }
        XCTAssertGreaterThanOrEqual(hidden, 2, "the pawn must really stand in front of f3 in some views")
    }

    func testOtherPiecesCanStillBeChosenAndTaken() throws {
        let model = try model()
        let position = Position(fen: "4k3/8/8/3p4/4B3/8/PPPP1PPP/RNBQK1NR w KQ - 0 1")!
        let e4 = Squares.parse("e4")!, f2 = Squares.parse("f2")!, d5 = Squares.parse("d5")!
        model.stage(game: Game(start: position), opponent: .local, selection: e4)
        // The foot of the pawn, on its own square, still picks the pawn.
        XCTAssertEqual(hover(centre(f2, model), model), f2)
        model.board.click(at: centre(f2, model), in: size)
        XCTAssertEqual(model.selection, f2)
        // The head of an enemy piece takes it, also where the board behind it is no legal square.
        for view in views(black: false) {
            model.stage(game: Game(start: position), opponent: .local, selection: e4)
            model.board.camera = view.camera
            var hit = OrbitCamera.Hit()
            hit.piece = d5
            XCTAssertEqual(model.target(hit), .move(to: d5))
            let point = try XCTUnwrap(visiblePoint(d5, model))
            XCTAssertNotNil(hover(point, model))
            hit.board = Squares.parse("h8")
            model.click(hit)
            XCTAssertEqual(model.game.moves.map(\.san), ["Bxd5"], view.name)
        }
        // An en passant pawn can be clicked as well as the square behind it.
        model.stage(game: Game(start: Position(fen: "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1")!), opponent: .local, selection: Squares.parse("e5"))
        var pawn = OrbitCamera.Hit()
        pawn.piece = d5
        XCTAssertEqual(model.target(pawn), .move(to: Squares.parse("d6")!))
        // Nothing legal and nothing of one's own: the selection ends.
        model.click(OrbitCamera.Hit())
        XCTAssertNil(model.selection)
    }

    // MARK: Sweep

    /// Every kind of friendly piece in front of every square that another piece can go to.
    func testNoFriendlyPieceHidesALegalSquare() throws {
        let model = try model(), queen = { (side: Side) in Piece(side, .queen) }
        var hidden = 0, wrong = 0, moved = 0, kinds: [PieceKind: Int] = [:]
        for side in [Side.white, .black] {
            for black in [false, true] {
                for view in views(black: black) {
                    model.board.camera = view.camera
                    for kind in [PieceKind.king, .queen, .bishop, .knight, .rook, .pawn] {
                        let lone = (0..<64).map { kind == .pawn && ($0 / 8 == 0 || $0 / 8 == 7) ? nil : Self.bare($0, Piece(side, kind)) }
                        for target in 0..<64 {
                            let point = centre(target, model)
                            for blocker in 0..<64 where blocker != target && abs(blocker % 8 - target % 8) <= 2 && abs(blocker / 8 - target / 8) <= 2 {
                                guard let alone = lone[blocker] else { continue }
                                let hit = view.camera.pick(SIMD2(Float(point.x / size.width), Float(point.y / size.height)), aspect: Float(size.width / size.height), position: alone)
                                guard hit.piece == blocker else { continue }
                                guard let set = Self.setup(target, blocker, Piece(side, kind), mover: queen(side)) else { continue }
                                hidden += 1
                                kinds[kind, default: 0] += 1
                                let found = BoardPicker.target(view.camera.pick(SIMD2(Float(point.x / size.width), Float(point.y / size.height)), aspect: Float(size.width / size.height), position: set.position), in: set.position, selection: set.from)
                                if found != .move(to: target) { wrong += 1 }
                                // The whole way through the app, for a part of them.
                                guard hidden % 7 == 0 else { continue }
                                let camera = model.board.camera
                                model.stage(game: Game(start: set.position), opponent: .local, selection: set.from)
                                model.board.camera = camera
                                if hover(point, model) != target { wrong += 1 }
                                model.board.click(at: point, in: size)
                                if model.game.lastMove?.from == set.from, model.game.lastMove?.to == target { moved += 1 } else { wrong += 1 }
                            }
                        }
                    }
                }
            }
        }
        print("Occluded squares: \(hidden) checked, \(moved) also clicked through the app, \(wrong) wrong, by blocker \(kinds)")
        XCTAssertEqual(wrong, 0)
        XCTAssertGreaterThan(moved, 500)
        for kind in [PieceKind.king, .queen, .bishop, .knight, .rook, .pawn] { XCTAssertGreaterThan(kinds[kind] ?? 0, 100, "\(kind)") }
    }

    private static func fen(_ pieces: [Square: Piece], _ side: Side) -> String {
        let rows = (0..<8).reversed().map { rank -> String in
            var row = "", empty = 0
            for file in 0..<8 {
                if let piece = pieces[rank * 8 + file] {
                    if empty > 0 { row += String(empty) }
                    empty = 0
                    row.append(piece.fenCharacter)
                } else { empty += 1 }
            }
            return row + (empty > 0 ? String(empty) : "")
        }
        return rows.joined(separator: "/") + (side == .white ? " w - - 0 1" : " b - - 0 1")
    }

    /// The blocker with two kings somewhere, only to ask what the ray meets.
    private static func bare(_ blocker: Square, _ piece: Piece) -> Position {
        for own in 0..<64 {
            for other in 0..<64 where own != blocker && other != blocker && max(abs(own % 8 - other % 8), abs(own / 8 - other / 8)) > 1 {
                var pieces = [other: Piece(piece.side.other, .king), blocker: piece]
                if piece.kind != .king { pieces[own] = Piece(piece.side, .king) }
                if max(abs(blocker % 8 - other % 8), abs(blocker / 8 - other / 8)) > 1, let position = Position(fen: fen(pieces, piece.side)) { return position }
            }
        }
        fatalError("no room for the kings")
    }

    /// A legal position in which the mover can go to the target while the blocker stands in front of it.
    private static func setup(_ target: Square, _ blocker: Square, _ piece: Piece, mover: Piece) -> (position: Position, from: Square)? {
        for from in 0..<64 where from != target && from != blocker {
            for other in [0, 7, 56, 63, 3, 60, 24, 39] where ![target, blocker, from].contains(other) {
                for own in piece.kind == .king ? [blocker] : [7, 0, 63, 56, 4, 59, 31, 32] {
                    guard own == blocker || ![target, blocker, from, other].contains(own) else { continue }
                    var pieces = [from: mover, blocker: piece, other: Piece(mover.side.other, .king)]
                    pieces[own] = Piece(mover.side, .king)
                    guard let position = Position(fen: fen(pieces, mover.side)), !position.isAttacked(other, by: mover.side),
                          position.legalMoves(from: from).contains(where: { $0.to == target }) else { continue }
                    return (position, from)
                }
            }
        }
        return nil
    }

    // MARK: Whole games

    private struct Tally {
        var games = 0, plies = 0, captures = 0, castles = 0, enPassant = 0, promotions = 0, checks = 0, pins = 0
        var hiddenTargets = 0, turnedCamera = 0
        /// Games that the rules ended, not a player.
        var finished = 0
        var endings: [String: Int] = [:]
    }

    /// Repeatable random numbers.
    private struct Dice {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next(_ count: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(count))
        }
    }

    private enum Player { case random, computer(AITier) }

    /// A whole game to its end by the rules. Castling, en passant and promotion are chosen more often than chance would.
    private func playOut(_ seed: UInt64, from start: Position = .start, white: Player, black: Player) -> Game {
        let engines = [ChessAI(tableBits: 14), ChessAI(tableBits: 14)]
        var game = Game(start: start), dice = Dice(seed), opening = start == .start ? 2 : 0
        while !game.isOver, game.moves.count < 1_200 {
            let isWhite = game.position.sideToMove == .white
            var player = isWhite ? white : black
            // Random first moves keep the games apart.
            if opening > 0 { player = .random }
            opening -= 1
            switch player {
            case .random:
                let moves = game.position.legalMoves().sorted { $0.raw < $1.raw }, rare = moves.filter { $0.isEnPassant || $0.isCastle || $0.isPromotion }
                game.play(!rare.isEmpty && dice.next(2) == 0 ? rare[dice.next(rare.count)] : moves[dice.next(moves.count)])
            case .computer(let tier):
                let choice = engines[isWhite ? 0 : 1].chooseMove(game.position, history: game.history, configuration: AIConfiguration(tier: tier, backend: .cpuFallback, seed: seed))
                guard let choice, game.play(choice.move) else {
                    XCTFail("the computer chose no legal move in \(game.position.fen)")
                    return game
                }
            }
        }
        XCTAssertTrue(game.isOver, "game \(seed) did not end")
        return game
    }

    /// Rules that must hold after every half-move, checked without the code that made the move.
    private func checkRules(_ before: Position, _ played: PlayedMove, _ after: Position, _ tally: inout Tally) {
        let move = played.move, side = played.piece.side, legal = before.legalMoves()
        XCTAssertEqual(Set(legal).count, legal.count)
        XCTAssertEqual(before.move(san: played.san), move)
        XCTAssertEqual(before.move(uci: move.uci), move)
        XCTAssertFalse(after.isAttacked(after.kingSquare(side), by: side.other), "a king was left in check")
        XCTAssertEqual(after.sideToMove, side.other)
        XCTAssertNil(after.piece(at: move.from))
        XCTAssertEqual(after.piece(at: move.to), Piece(side, move.promotion ?? played.piece.kind))
        XCTAssertEqual(after.pieces.count, before.pieces.count - (move.isCapture ? 1 : 0))
        XCTAssertEqual(after.halfmoveClock, move.isCapture || played.piece.kind == .pawn ? 0 : before.halfmoveClock + 1)
        let copy = Position(fen: after.fen)
        XCTAssertEqual(copy?.fen, after.fen)
        XCTAssertEqual(copy?.key, after.key, "the running hash equals a fresh one: \(after.fen)")
        XCTAssertEqual(after.isCheck, played.san.hasSuffix("+") || played.san.hasSuffix("#"))
        if move.isCapture { tally.captures += 1 }
        if move.isPromotion { tally.promotions += 1 }
        if after.isCheck { tally.checks += 1 }
        if move.isEnPassant {
            tally.enPassant += 1
            XCTAssertNil(after.piece(at: move.to + (side == .white ? -8 : 8)))
        }
        if move.isCastle {
            tally.castles += 1
            XCTAssertEqual(after.piece(at: (move.from + move.to) / 2), Piece(side, .rook))
            XCTAssertFalse(before.isCheck)
        }
        // A piece that may not move at all although it could without its king is pinned.
        let king = before.kingSquare(side)
        for (square, piece) in before.pieces where piece.side == side && piece.kind != .king && !before.isCheck {
            let free = legal.filter { $0.from == square }
            if free.isEmpty, piece.kind == .knight, (0..<64).contains(where: { to in
                let d = (abs(to % 8 - square % 8), abs(to / 8 - square / 8))
                return (d == (1, 2) || d == (2, 1)) && before.piece(at: to)?.side != side
            }) {
                tally.pins += 1
                XCTAssertTrue(square % 8 == king % 8 || square / 8 == king / 8 || abs(square % 8 - king % 8) == abs(square / 8 - king / 8))
            }
        }
    }

    /// Plays a game again with the mouse alone: click the piece, hover over its square, click the square.
    private func clickThrough(_ game: Game, _ model: AppModel, _ tally: inout Tally) {
        model.start(opponent: .local, side: .white, minutes: 0, from: Game(start: game.start))
        // Whatever the last game left behind is gone.
        XCTAssertTrue(model.game.moves.isEmpty && !model.showsResult && model.selection == nil && model.promotionChoices.isEmpty && !model.canUndo)
        XCTAssertEqual(model.board.marks.values.filter { $0.contains(.lastMove) || $0.contains(.selected) }.count, 0)
        checkScene(model.board, game.start, "new game")
        var heard: [SoundEvent] = []
        model.sound.onSound = { heard.append($0.event) }
        defer { model.sound.onSound = nil }
        let sets = [views(black: false), views(black: true)]
        for (index, played) in game.moves.enumerated() {
            heard = []
            let move = played.move, views = sets[(index / 3 + tally.games) % 2], view = views[(index + tally.games) % views.count]
            checkRules(game.positions[index], played, game.positions[index + 1], &tally)
            model.board.camera = view.camera
            if let point = visiblePoint(move.from, model) { model.board.click(at: point, in: size) } else {
                // The piece is out of sight. A player would turn the board, and so does the test. The selection stays.
                tally.turnedCamera += 1
                model.board.camera = OrbitCamera(preset: .overhead)
                visiblePoint(move.from, model).map { model.board.click(at: $0, in: size) }
                model.board.camera = view.camera
            }
            guard model.selection == move.from else { return XCTFail("\(view.name): \(played.san) did not select \(Squares.name(move.from)), \(String(describing: model.game.outcome)), \(game.positions[index].fen)") }
            let point = centre(move.to, model), seen = model.board.pick(point, in: size).piece
            if let seen, seen != move.to { tally.hiddenTargets += 1 }
            guard hover(point, model) == move.to else { return XCTFail("\(view.name): hover missed \(played.san)") }
            model.board.click(at: point, in: size)
            if let kind = move.promotion { model.choosePromotion(kind) }
            guard model.game.moves.count == index + 1, model.game.lastMove == move, model.game.position == game.positions[index + 1] else {
                return XCTFail("\(view.name): \(played.san) became \(model.game.moves.last?.san ?? "nothing")")
            }
            tally.plies += 1
            checkScene(model.board, game.positions[index + 1], played.san)
            XCTAssertEqual(heard, [.select] + SoundEvent.sounds(for: model.game.moves.last!, ending: model.game.outcome), "\(played.san): each sound once")
            // Réti and Alekhine repeated a position three times and played on. The app would have called it a draw.
            if model.game.isOver, index + 1 < game.moves.count { model.stage(game: game.truncated(to: index + 1), opponent: .local) }
        }
        tally.games += 1
        guard let outcome = game.outcome else { return XCTFail("the game did not end") }
        tally.endings[outcome.reason.rawValue, default: 0] += 1
        // A recorded resignation or flag fall is not on the board.
        guard outcome.reason != .resignation, outcome.reason != .timeout else { return }
        tally.finished += 1
        XCTAssertEqual(model.game.outcome, outcome)
        XCTAssertTrue(model.showsResult)
        XCTAssertTrue(model.status.hasSuffix(outcome.reason.title), model.status)
        heard = []
        for square in 0..<64 {
            XCTAssertNil(hover(centre(square, model), model))
            model.board.click(at: centre(square, model), in: size)
        }
        XCTAssertTrue(heard.isEmpty && model.selection == nil && model.game.moves.count == game.moves.count, "a finished game does not react")
    }

    private static let endgames = [
        "8/8/8/4k3/8/8/8/KQ6 w - - 0 1", "8/8/8/4k3/8/8/8/KR6 w - - 0 1", "8/8/8/4k3/8/8/8/KBB5 w - - 0 1", "8/4P3/8/4K3/8/8/k7/8 w - - 0 1", "4k3/8/4K3/4P3/8/8/8/8 w - - 0 1",
        "8/5k2/8/8/2r5/8/3QK3/8 w - - 0 1", "8/P4k2/8/8/8/8/p4K2/8 b - - 0 1", "4k3/pppp4/8/8/8/8/4PPPP/4K3 w - - 0 1", "r3k3/8/8/8/8/8/8/4K2R w Kq - 0 1",
        "6k1/5ppp/8/8/8/8/r4PPP/1R4K1 w - - 0 1"
    ]

    /// All moves of late positions from all views, both hovering and clicking.
    func testEveryMoveOfEndgamesCanBeClicked() throws {
        let model = try model()
        var count = 0
        for fen in Self.endgames {
            let position = Position(fen: fen)!
            for view in views(black: false) + views(black: true) {
                for move in position.legalMoves() where move.promotion == nil || move.promotion == .rook {
                    model.stage(game: Game(start: position), opponent: .local, selection: move.from)
                    model.board.camera = view.camera
                    let point = centre(move.to, model)
                    XCTAssertEqual(hover(point, model), move.to, "\(view.name) \(fen) \(move.uci)")
                    model.board.click(at: point, in: size)
                    if move.isPromotion { model.choosePromotion(.rook) }
                    XCTAssertEqual(model.game.lastMove, move, "\(view.name) \(fen)")
                    checkScene(model.board, position.making(move), move.uci)
                    count += 1
                }
            }
        }
        print("Endgame clicks: \(count)")
        XCTAssertGreaterThan(count, 1_500)
    }

    func testWholeGamesPlayedWithTheMouse() throws {
        let model = try model()
        var tally = Tally()
        for seed in 1...50 { clickThrough(playOut(UInt64(seed), white: .random, black: .random), model, &tally) }
        let tiers = [AITier.novice, .casual, .club]
        for seed in 1...20 {
            clickThrough(playOut(UInt64(seed), white: .computer(tiers[seed % 3]), black: .computer(tiers[(seed / 3) % 3])), model, &tally)
            clickThrough(playOut(UInt64(seed), white: seed % 2 == 0 ? .random : .computer(.casual), black: seed % 2 == 0 ? .computer(.casual) : .random), model, &tally)
        }
        for (seed, fen) in Self.endgames.enumerated() { clickThrough(playOut(UInt64(seed + 1), from: Position(fen: fen)!, white: .computer(.club), black: .computer(.club)), model, &tally) }
        for classic in ClassicGames.all { clickThrough(try classic.game(), model, &tally) }
        // Endings that random play may miss.
        for (fen, line, reason) in [("k7/8/8/1Q6/8/8/8/K7 w - - 0 1", "Qb6", GameEnd.stalemate), ("6k1/8/8/8/8/8/8/K6R w - - 99 80", "Kb2", .fiftyMoves),
                                    ("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "Nf3 Nf6 Ng1 Ng8 Nf3 Nf6 Ng1 Ng8", .repetition),
                                    ("k7/8/8/8/8/8/1p6/K7 w - - 0 1", "Kxb2", .insufficientMaterial)] {
            var game = Game(start: Position(fen: fen)!)
            for san in line.split(separator: " ") { XCTAssertTrue(game.play(san: String(san)), "\(san)") }
            XCTAssertEqual(game.outcome?.reason, reason)
            clickThrough(game, model, &tally)
            XCTAssertEqual(model.game.outcome?.reason, reason)
        }
        print("Mouse games: \(tally)")
        XCTAssertEqual(tally.games, 122)
        XCTAssertGreaterThanOrEqual(tally.finished, 104)
        for count in [tally.captures, tally.castles, tally.enPassant, tally.promotions, tally.checks, tally.pins] { XCTAssertGreaterThan(count, 10) }
        for reason in [GameEnd.checkmate, .stalemate, .repetition, .fiftyMoves, .insufficientMaterial] { XCTAssertGreaterThan(tally.endings[reason.rawValue] ?? 0, 0, "\(reason)") }
        XCTAssertGreaterThan(tally.hiddenTargets, 200)
    }
}
