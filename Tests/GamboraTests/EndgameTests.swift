import XCTest
@testable import GamboraCore

/// Ways a game can end, and the moves that are easy to get wrong late in a game.
final class EndgameTests: XCTestCase {
    private func game(_ fen: String, _ line: String = "", file: StaticString = #filePath, at row: UInt = #line) -> Game {
        guard let position = Position(fen: fen) else {
            XCTFail("bad FEN \(fen)", file: file, line: row)
            return Game()
        }
        var game = Game(start: position)
        for san in line.split(separator: " ") { XCTAssertTrue(game.play(san: String(san)), "\(san) in \(game.position.fen)", file: file, line: row) }
        return game
    }

    private func checkers(_ position: Position) -> Int {
        let side = position.sideToMove
        return position.attackers(of: position.kingSquare(side), by: side.other, occupied: position.bitboard(.white) | position.bitboard(.black)).nonzeroBitCount
    }

    // MARK: Mate

    func testMatingPatterns() {
        for (name, fen, move, count) in [
            ("back rank", "6k1/5ppp/8/8/8/8/8/K3R3 w - - 0 1", "Re8#", 1), ("back rank, Black", "k3r3/8/8/8/8/8/5PPP/6K1 b - - 0 1", "Re1#", 1),
            ("smothered", "6rk/6pp/8/6N1/8/8/8/K7 w - - 0 1", "Nf7#", 1), ("double check", "6rk/6p1/7N/8/8/8/8/K6R w - - 0 1", "Nf7#", 2),
            ("discovered check", "6rk/6p1/7N/8/8/8/8/K6R w - - 0 1", "Nf5#", 1), ("queen", "7k/8/5KQ1/8/8/8/8/8 w - - 0 1", "Qg7#", 1),
            ("two rooks", "7k/R7/1R6/8/8/8/8/K7 w - - 0 1", "Rb8#", 1), ("on the last half-move of fifty", "7k/8/6K1/8/8/8/R7/8 w - - 99 80", "Ra8#", 1)
        ] {
            let played = game(fen, move), side = played.moves[0].piece.side
            XCTAssertEqual(played.outcome, GameOutcome(winner: side, reason: .checkmate), name)
            XCTAssertEqual(played.moves[0].san, move, name)
            XCTAssertTrue(played.position.legalMoves().isEmpty, name)
            XCTAssertEqual(checkers(played.position), count, name)
        }
        // The same mate with one way out is only a check.
        XCTAssertNil(game("6k1/5pp1/7p/8/8/8/8/K3R3 w - - 0 1", "Re8+").outcome)
    }

    // MARK: Draws

    func testStalemates() {
        for (fen, move) in [("7k/8/6K1/8/8/8/8/5Q2 w - - 0 1", "Qf7"), ("k7/8/8/1Q6/8/8/8/K7 w - - 0 1", "Qb6"), ("7k/7P/8/6K1/8/8/8/8 w - - 0 1", "Kg6"),
                            ("8/5P1k/5K2/8/8/8/8/8 w - - 0 1", "f8=Q")] {
            XCTAssertEqual(game(fen, move).outcome, GameOutcome(winner: nil, reason: .stalemate), fen)
        }
        XCTAssertNil(game("8/5P1k/5K2/8/8/8/8/8 w - - 0 1", "f8=R").outcome, "the rook leaves h6 free")
        XCTAssertNil(game("7k/7p/8/6K1/8/8/8/5Q2 w - - 0 1", "Qf7").outcome, "the pawn can still move")
    }

    func testRepetitionRespectsCastlingRights() {
        // The rook leaves a1 and returns: the board looks the same, but castling is gone.
        let start = "4k3/8/8/8/8/8/8/R3K2R w KQ - 0 1", round = "Rb1 Kd8 Ra1 Ke8 "
        let twice = game(start, round + round)
        XCTAssertEqual(twice.positions.filter { $0.fen.split(separator: " ")[0] == twice.position.fen.split(separator: " ")[0] && $0.sideToMove == .white }.count, 3)
        XCTAssertNil(twice.outcome)
        XCTAssertEqual(game(start, round + round + "Rb1").outcome?.reason, .repetition)
        XCTAssertEqual(game("4k3/8/8/8/8/8/8/R3K2R w - - 0 1", round + round).outcome?.reason, .repetition)
    }

    func testRepetitionRespectsEnPassant() {
        // After e4 Black could take on e3. When the position returns, that right is gone.
        let start = "4k3/8/8/8/3p4/8/4P3/4K1N1 w - - 0 1", round = "Ke7 Nf3 Ke8 Ng1 "
        let twice = game(start, "e4 " + round + round)
        XCTAssertNotEqual(twice.positions[1].enPassant, -1)
        XCTAssertNil(twice.outcome)
        XCTAssertEqual(game(start, "e4 " + round + round + "Ke7").outcome?.reason, .repetition)
    }

    func testFiftyMoveClockIsReset() {
        XCTAssertEqual(game("6k1/8/8/8/8/8/P7/K6R w - - 99 80", "Rg1+").outcome?.reason, .fiftyMoves)
        for (fen, move) in [("6k1/8/8/8/8/8/P7/K6R w - - 99 80", "a3"), ("6k1/8/8/8/8/7p/8/K6R w - - 99 80", "Rxh3"), ("6k1/P7/8/8/8/8/8/K6R w - - 99 80", "a8=N")] {
            let played = game(fen, move)
            XCTAssertNil(played.outcome, fen)
            XCTAssertEqual(played.position.halfmoveClock, 0)
        }
    }

    func testMaterialThatCannotMate() {
        for fen in ["8/8/4k3/8/8/3K4/8/8 w - - 0 1", "8/8/4k3/8/8/3K4/8/5B2 w - - 0 1", "8/8/4k3/8/8/3K4/8/5N2 b - - 0 1", "2b5/8/4k3/8/8/3K4/8/8 w - - 0 1",
                    "8/8/4k3/2b5/8/3K4/8/2B5 w - - 0 1", "8/8/4k3/2b5/8/B2K4/8/2B5 w - - 0 1"] {
            XCTAssertEqual(game(fen).outcome, GameOutcome(winner: nil, reason: .insufficientMaterial), fen)
        }
        // K+B against K+N, two knights, bishops on both colours, and any pawn or heavy piece can still mate.
        for fen in ["8/8/4k3/2n5/8/3K4/8/2B5 w - - 0 1", "8/8/4k3/2b5/8/3K4/8/2N5 w - - 0 1", "8/8/4k3/8/8/3K4/8/1NN5 w - - 0 1", "8/8/4k3/2n5/8/3K4/8/2N5 w - - 0 1",
                    "8/8/4k3/2b5/8/3K4/8/5B2 w - - 0 1", "8/8/4k3/8/8/3K4/8/2BN4 w - - 0 1", "8/8/4k3/8/8/3K3P/8/8 w - - 0 1", "8/8/4k3/8/8/3K3R/8/8 b - - 0 1"] {
            XCTAssertNil(game(fen).outcome, fen)
        }
        XCTAssertEqual(game("8/8/4k3/8/8/3r4/3K4/8 w - - 0 1", "Kxd3").outcome?.reason, .insufficientMaterial, "the last capture ends the game")
    }

    func testFlagFallAgainstABareKingIsADraw() {
        var bare = game("8/8/4k3/8/8/3K4/8/5R2 w - - 0 1", "Rf2")
        bare.finish(.timeout, loser: .white)
        XCTAssertEqual(bare.outcome, GameOutcome(winner: nil, reason: .timeout))
        var rook = game("8/8/4k3/8/8/3K4/8/5R2 w - - 0 1", "Rf2")
        rook.finish(.timeout, loser: .black)
        XCTAssertEqual(rook.outcome, GameOutcome(winner: .white, reason: .timeout))
    }

    // MARK: Promotion

    func testEveryPromotionWithAndWithoutCapture() {
        for (fen, squares) in [("1n5k/P7/8/8/8/8/8/K7 w - - 0 1", ["a8", "xb8"]), ("k7/8/8/8/8/8/p7/1N5K b - - 0 1", ["a1", "xb1"])] {
            let start = Position(fen: fen)!, side = start.sideToMove
            for (index, target) in squares.enumerated() {
                for kind in [PieceKind.queen, .rook, .bishop, .knight] {
                    let square = index == 0 ? (side == .white ? 56 : 0) : (side == .white ? 57 : 1)
                    let move = start.legalMoves().first { $0.to == square && $0.promotion == kind }!
                    var played = Game(start: start)
                    XCTAssertTrue(played.play(move))
                    XCTAssertTrue(played.moves[0].san.hasPrefix((index == 0 ? target : "a" + target) + "="), played.moves[0].san)
                    XCTAssertEqual(played.position.piece(at: square), Piece(side, kind))
                    XCTAssertEqual(played.position.bitboard(side, .pawn), 0)
                    XCTAssertEqual(played.moves[0].captured?.kind, index == 0 ? nil : .knight)
                    XCTAssertTrue(played.undo())
                    XCTAssertEqual(played.position, start)
                }
            }
        }
    }

    func testPromotionWithCheckAndMate() {
        XCTAssertEqual(game("6k1/4Pppp/8/8/8/8/8/K7 w - - 0 1", "e8=Q#").outcome?.reason, .checkmate)
        XCTAssertEqual(game("6k1/4Pppp/8/8/8/8/8/K7 w - - 0 1", "e8=R#").outcome?.reason, .checkmate)
        XCTAssertEqual(game("3r2k1/4Pppp/8/8/8/8/8/K7 w - - 0 1", "exd8=Q#").outcome?.reason, .checkmate)
        XCTAssertNil(game("6k1/4Pppp/8/8/8/8/8/K7 w - - 0 1", "e8=B").outcome)
        let fork = game("8/4P1k1/8/8/8/8/8/K6R w - - 0 1", "e8=N+")
        XCTAssertNil(fork.outcome)
        XCTAssertTrue(fork.position.isCheck)
    }

    // MARK: En passant, pins and castling

    func testEnPassantAndPins() {
        XCTAssertFalse(Position(fen: "8/8/8/K2pP2r/8/8/8/7k w - d6 0 1")!.legalMoves().contains(where: \.isEnPassant), "both pawns leave the rank")
        XCTAssertFalse(Position(fen: "4r2k/8/8/3pP3/8/8/8/4K3 w - d6 0 1")!.legalMoves().contains(where: \.isEnPassant), "pinned on the file")
        // Taking the pawn that gives check is allowed.
        let saved = Position(fen: "8/8/8/2k5/3Pp3/8/8/4K3 b - d3 0 1")!
        XCTAssertTrue(saved.isCheck)
        XCTAssertTrue(saved.legalMoves().contains(where: \.isEnPassant))
        // The right lasts for one move.
        var late = game("4k3/3p4/8/4P3/8/8/8/4K3 b - - 0 1", "d5")
        XCTAssertTrue(late.position.legalMoves().contains(where: \.isEnPassant))
        for san in ["Kd2", "Kd8"] { late.play(san: san) }
        XCTAssertFalse(late.position.legalMoves().contains(where: \.isEnPassant))
    }

    func testAbsolutePinsAndDoubleCheck() {
        func targets(_ fen: String, _ from: String) -> Set<String> { Set(Position(fen: fen)!.legalMoves(from: Squares.parse(from)!).map { Squares.name($0.to) }) }
        XCTAssertEqual(targets("4r1k1/8/8/8/8/4N3/8/4K3 w - - 0 1", "e3"), [])
        XCTAssertEqual(targets("4r1k1/8/8/8/8/4B3/8/4K3 w - - 0 1", "e3"), [])
        XCTAssertEqual(targets("4r1k1/8/8/8/8/4R3/8/4K3 w - - 0 1", "e3"), ["e2", "e4", "e5", "e6", "e7", "e8"])
        XCTAssertEqual(targets("6k1/8/8/8/1b6/8/3B4/4K3 w - - 0 1", "d2"), ["c3", "b4"])
        XCTAssertEqual(targets("6k1/8/8/8/1b6/8/3P4/4K3 w - - 0 1", "d2"), [])
        let double = Position(fen: "4r1k1/8/8/8/1b5Q/8/8/4K3 w - - 0 1")!
        XCTAssertEqual(checkers(double), 2)
        XCTAssertFalse(double.legalMoves().isEmpty)
        XCTAssertTrue(double.legalMoves().allSatisfy { $0.from == 4 }, "only the king may move")
    }

    func testCastlingForBothSides() {
        func castles(_ fen: String) -> Set<String> { Set(Position(fen: fen)!.legalMoves().filter(\.isCastle).map(\.uci)) }
        let home = "r3k2r/8/8/8/8/8/8/R3K2R"
        XCTAssertEqual(castles(home + " w KQkq - 0 1"), ["e1g1", "e1c1"])
        XCTAssertEqual(castles(home + " b KQkq - 0 1"), ["e8g8", "e8c8"])
        XCTAssertEqual(castles("r3k2r/8/8/8/8/2K5/8/4R3 b kq - 0 1"), [], "in check")
        XCTAssertEqual(castles("r3k2r/8/8/8/8/2K5/8/5R2 b kq - 0 1"), ["e8c8"], "f8 is attacked")
        XCTAssertEqual(castles("r3k2r/8/8/8/8/2K5/8/3R4 b kq - 0 1"), ["e8g8"], "d8 is attacked")
        XCTAssertEqual(castles("r3k2r/8/8/8/8/2K5/8/1R6 b kq - 0 1"), ["e8g8", "e8c8"], "b8 may be attacked")
        for (move, rook, king) in [("O-O", 5, 6), ("O-O-O", 3, 2)] {
            for (turn, row) in [("w", 0), ("b", 56)] {
                let after = game("\(home) \(turn) KQkq - 0 1", move).position, side: Side = turn == "w" ? .white : .black
                XCTAssertEqual(after.piece(at: row + rook), Piece(side, .rook))
                XCTAssertEqual(after.piece(at: row + king), Piece(side, .king))
                XCTAssertEqual(after.fen.split(separator: " ")[2], side == .white ? "kq" : "KQ")
            }
        }
        // Rooks taken at home take their castling with them.
        XCTAssertEqual(game(home + " w KQkq - 0 1", "Rxa8+").position.fen.split(separator: " ")[2], "Kk")
        XCTAssertEqual(game(home + " b KQkq - 0 1", "Rxh1+").position.fen.split(separator: " ")[2], "Qq")
        XCTAssertEqual(castles("r3k3/8/8/8/8/8/6n1/R3K3 w Qq - 0 1"), [], "check by a knight")
    }
}
