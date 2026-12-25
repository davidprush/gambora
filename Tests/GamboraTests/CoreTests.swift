import XCTest
@testable import GamboraCore

final class PerftTests: XCTestCase {
    private func check(_ fen: String, _ expected: [Int], file: StaticString = #filePath, line: UInt = #line) {
        let position = Position(fen: fen)!
        var counted: [Int] = []
        for (index, count) in expected.enumerated() {
            counted.append(position.perft(index + 1))
            XCTAssertEqual(counted[index], count, "depth \(index + 1) of \(fen)", file: file, line: line)
        }
        print("Perft \(fen): \(counted)")
    }

    func testInitialPosition() { check(Position.start.fen, [20, 400, 8_902, 197_281, 4_865_609]) }
    func testKiwipete() { check("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", [48, 2_039, 97_862, 4_085_603]) }
    func testEnPassantPins() { check("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", [14, 191, 2_812, 43_238, 674_624]) }
    func testPromotionsAndCastling() {
        check("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", [6, 264, 9_467, 422_333])
        check("r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ - 0 1", [6, 264, 9_467, 422_333])
    }
    func testPosition5() { check("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", [44, 1_486, 62_379, 2_103_487]) }
    func testPosition6() { check("r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10", [46, 2_079, 89_890]) }
    func testPromotionEdge() { check("n1n5/PPPk4/8/8/8/8/4Kppp/5N1N b - - 0 1", [24, 496, 9_483, 182_838]) }
}

final class RulesTests: XCTestCase {
    func testMagicsMatchRayWalk() {
        var random = SplitMix64(seed: 7)
        for square in 0..<64 {
            for _ in 0..<200 {
                let occupied = random.next() & random.next()
                XCTAssertEqual(Attacks.rook(square, occupied), Attacks.rayAttacks(square, occupied, diagonal: false))
                XCTAssertEqual(Attacks.bishop(square, occupied), Attacks.rayAttacks(square, occupied, diagonal: true))
            }
        }
    }

    func testIncrementalStateMatchesFENRebuild() {
        var random = SplitMix64(seed: 99)
        for _ in 0..<40 {
            var game = Game()
            while !game.isOver, game.moves.count < 160 {
                let legal = game.position.legalMoves()
                game.play(legal[Int(random.next() % UInt64(legal.count))])
                let rebuilt = Position(fen: game.position.fen)
                XCTAssertEqual(rebuilt, game.position)
                XCTAssertEqual(rebuilt?.key, game.position.key)
            }
            while game.undo() {}
            XCTAssertEqual(game.position, .start)
        }
    }

    func testCastlingBlockedThroughAndIntoCheck() {
        func castles(_ fen: String) -> Set<String> { Set(Position(fen: fen)!.legalMoves().filter(\.isCastle).map(\.uci)) }
        XCTAssertEqual(castles("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"), ["e1g1", "e1c1"])
        XCTAssertEqual(castles("4kr2/8/8/8/8/8/8/R3K2R w KQ - 0 1"), ["e1c1"], "through check")
        XCTAssertEqual(castles("4k1r1/8/8/8/8/8/8/R3K2R w KQ - 0 1"), ["e1c1"], "into check")
        XCTAssertEqual(castles("4k3/4r3/8/8/8/8/8/R3K2R w KQ - 0 1"), [], "out of check")
        XCTAssertEqual(castles("1r2k3/8/8/8/8/8/8/R3K2R w KQ - 0 1"), ["e1g1", "e1c1"], "b1 attacked is allowed")
        XCTAssertEqual(castles("4k3/8/8/8/8/8/8/RN2K1NR w KQ - 0 1"), [], "path occupied")
        XCTAssertEqual(castles("4k3/8/8/8/8/8/8/R3K2R w - - 0 1"), [], "no rights")
    }

    func testCastlingRightsLostWhenRookIsCaptured() {
        var position = Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1")!
        position.make(position.legalMoves().first { $0.from == Squares.parse("h8") && $0.to == Squares.parse("h1") }!)
        XCTAssertEqual(position.fen.split(separator: " ")[2], "Qq")
    }

    func testEnPassantHorizontalPinIsIllegal() {
        let position = Position(fen: "8/8/8/K2pP2r/8/8/8/7k w - d6 0 1")!
        XCTAssertFalse(position.legalMoves().contains(where: \.isEnPassant))
        XCTAssertEqual(position.enPassant, -1)
        let free = Position(fen: "8/8/8/3pP3/8/8/8/K6k w - d6 0 1")!
        XCTAssertTrue(free.legalMoves().contains(where: \.isEnPassant))
        let after = free.making(free.legalMoves().first(where: \.isEnPassant)!)
        XCTAssertNil(after.piece(at: Squares.parse("d5")!))
    }

    func testPromotionChoices() {
        let position = Position(fen: "8/P6k/8/8/8/8/8/K7 w - - 0 1")!
        XCTAssertEqual(Set(position.legalMoves().compactMap(\.promotion)), [.queen, .rook, .bishop, .knight])
        XCTAssertEqual(position.making(position.move(uci: "a7a8n")!).piece(at: 56), Piece(.white, .knight))
    }

    private func outcome(_ fen: String) -> GameOutcome? { Game(start: Position(fen: fen)!).outcome }

    func testCheckmateAndStalemate() {
        var game = Game()
        for san in ["f3", "e5", "g4", "Qh4#"] { XCTAssertTrue(game.play(san: san)) }
        XCTAssertEqual(game.outcome, GameOutcome(winner: .black, reason: .checkmate))
        XCTAssertFalse(game.play(san: "a3"))
        XCTAssertEqual(outcome("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")?.reason, .stalemate)
    }

    func testInsufficientMaterial() {
        for fen in ["8/8/8/4k3/8/8/8/K7 w - - 0 1", "8/8/8/4k3/8/8/8/KB6 w - - 0 1", "8/8/8/4k3/8/8/8/KN6 w - - 0 1",
                    "8/8/8/4k1b1/8/8/8/K1B5 w - - 0 1"] {
            XCTAssertEqual(outcome(fen)?.reason, .insufficientMaterial, fen)
        }
        for fen in ["8/8/8/4kb2/8/8/8/K1B5 w - - 0 1", "8/8/8/4k3/8/8/8/KNN5 w - - 0 1", "8/8/8/4k3/8/8/P7/K7 w - - 0 1"] {
            XCTAssertNil(outcome(fen), fen)
        }
    }

    func testThreefoldRepetition() {
        var game = Game()
        for san in ["Nf3", "Nf6", "Ng1", "Ng8", "Nf3", "Nf6", "Ng1"] { game.play(san: san) }
        XCTAssertNil(game.outcome)
        game.play(san: "Ng8")
        XCTAssertEqual(game.outcome?.reason, .repetition)
        XCTAssertTrue(game.undo())
        XCTAssertNil(game.outcome)
    }

    func testRepetitionIgnoresUnusableEnPassant() {
        // After 1.e4 no black pawn can capture en passant, so the position counts from its first occurrence.
        var game = Game()
        for san in ["e4", "Nf6", "Nf3", "Ng8", "Ng1", "Nf6", "Nf3", "Ng8", "Ng1"] { game.play(san: san) }
        XCTAssertEqual(game.outcome?.reason, .repetition)
    }

    func testFiftyMoveRule() {
        var game = Game(start: Position(fen: "7k/8/8/8/8/8/R7/K7 w - - 98 80")!)
        game.play(uci: "a2b2")
        XCTAssertNil(game.outcome)
        game.play(uci: "h8g8")
        XCTAssertEqual(game.outcome?.reason, .fiftyMoves)
        // Mate on the hundredth half move wins.
        var mate = Game(start: Position(fen: "7k/8/6K1/8/8/8/R7/8 w - - 99 80")!)
        mate.play(uci: "a2a8")
        XCTAssertEqual(mate.outcome?.reason, .checkmate)
    }

    func testTimeoutAgainstBareKingIsDrawn() {
        var game = Game(start: Position(fen: "7k/8/8/8/8/8/R7/K7 w - - 0 1")!)
        game.finish(.timeout, loser: .white)
        XCTAssertEqual(game.outcome, GameOutcome(winner: nil, reason: .timeout))
        var other = Game(start: Position(fen: "7k/8/8/8/8/8/R7/K7 w - - 0 1")!)
        other.finish(.timeout, loser: .black)
        XCTAssertEqual(other.outcome?.winner, .white)
    }
}

final class NotationTests: XCTestCase {
    func testFENRoundTrip() {
        for fen in ["rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                    "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R b Kq - 12 34",
                    "8/8/8/3pP3/8/8/8/K6k w - d6 0 7"] {
            XCTAssertEqual(Position(fen: fen)?.fen, fen)
        }
    }

    func testBadFENIsRejected() {
        for fen in ["", "8/8/8/8/8/8/8/8 w - - 0 1", "rnbqkbnr/pppppppp/9/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                    "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR x KQkq - 0 1", "4k3/8/8/8/8/8/8/P3K3 w - - 0 1",
                    "4k3/4R3/8/8/8/8/8/4K3 w - - 0 1"] {
            XCTAssertNil(Position(fen: fen), fen)
        }
    }

    func testSANDisambiguation() {
        let files = Position(fen: "4k3/8/8/8/8/8/4K3/R6R w - - 0 1")!
        XCTAssertEqual(files.san(files.move(uci: "a1d1")!), "Rad1")
        let ranks = Position(fen: "4k3/8/8/R7/8/8/4K3/R7 w - - 0 1")!
        XCTAssertEqual(ranks.san(ranks.move(uci: "a1a3")!), "R1a3")
        let both = Position(fen: "6k1/8/8/8/4Q2Q/8/8/K6Q w - - 0 1")!
        XCTAssertEqual(both.san(both.move(uci: "h4e1")!), "Qh4e1")
    }

    func testSANRoundTripOnRandomGames() {
        var random = SplitMix64(seed: 4)
        for _ in 0..<20 {
            var game = Game()
            while !game.isOver, game.moves.count < 120 {
                let legal = game.position.legalMoves()
                for move in legal { XCTAssertEqual(game.position.move(san: game.position.san(move)), move) }
                game.play(legal[Int(random.next() % UInt64(legal.count))])
            }
        }
    }

    func testPGNRoundTrip() throws {
        var game = Game()
        for san in ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7"] { XCTAssertTrue(game.play(san: san)) }
        game.finish(.agreement)
        let text = PGN.export(game, tags: [("White", "Rowan \"Ro\" Vale"), ("Black", "Mira Oduya")])
        let parsed = try PGN.parse(text)
        XCTAssertEqual(parsed.game.moves, game.moves)
        XCTAssertEqual(parsed.tag("White"), "Rowan \"Ro\" Vale")
        XCTAssertEqual(parsed.result, "1/2-1/2")
    }

    /// Threefold repetition and the 50-move rule must be claimed, so many recorded games play on past them.
    func testPGNPlaysOnPastClaimableDraws() throws {
        let shuffle = "1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6 4. Ng1 Ng8 5. Nf3 Nf6 6. Ng1 Ng8 "
        let won = try PGN.parse("[Result \"1-0\"]\n\n" + shuffle + "7. e4 f6 8. d4 g5 9. Qh5# 1-0")
        XCTAssertEqual(won.game.moves.count, 17)
        XCTAssertEqual(won.game.outcome?.reason, .checkmate)
        let resigned = try PGN.parse(shuffle + "7. e4 e5 0-1")
        XCTAssertEqual(resigned.game.moves.count, 14)
        XCTAssertEqual(resigned.result, "0-1")
        XCTAssertEqual(resigned.game.outcome?.winner, .black)
        XCTAssertEqual(try PGN.parse(shuffle + "7. e4 e5 *").result, "*")
        XCTAssertNil(try PGN.parse(shuffle + "7. e4 e5 *").game.outcome)
        XCTAssertEqual(try PGN.parse("1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6 4. Ng1 Ng8 1/2-1/2").game.outcome?.reason, .repetition)
        // The result tag counts when the moves carry none.
        XCTAssertEqual(try PGN.parse("[Result \"0-1\"]\n\n1. e4 e5").game.outcome?.winner, .black)

        // The 50-move counter passes 100 half-moves and the game still goes on.
        let late = try PGN.parse("[SetUp \"1\"]\n[FEN \"4k3/8/8/8/8/8/R7/4K3 w - - 98 80\"]\n\n80. Ra3 Kd8 81. Ra4 Kc7 82. Ra5 1-0")
        XCTAssertEqual(late.game.moves.count, 5)
        XCTAssertEqual(late.game.outcome?.winner, .white)
        // A game played here still ends by itself.
        var live = Game()
        for san in ["Nf3", "Nf6", "Ng1", "Ng8", "Nf3", "Nf6", "Ng1", "Ng8"] { live.play(san: san) }
        XCTAssertEqual(live.outcome?.reason, .repetition)
    }

    func testPGNInLatin1AndWithSeveralGames() throws {
        let text = "[White \"Jos\u{E9} N\u{FA}\u{F1}ez\"]\n[Black \"J\u{FC}rgen\"]\n\n1. e4 e5 1-0\n\n[White \"Second\"]\n\n1. d4 d5 0-1\n"
        let latin = try XCTUnwrap(text.data(using: .isoLatin1))
        XCTAssertNil(String(data: latin, encoding: .utf8))
        for data in [latin, Data(text.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)] {
            let parsed = try PGN.parse(PGN.text(data))
            XCTAssertEqual(parsed.tag("White"), "Jos\u{E9} N\u{FA}\u{F1}ez")
            XCTAssertEqual(parsed.game.moves.map(\.san), ["e4", "e5"])
            XCTAssertTrue(parsed.hasMoreGames)
        }
        XCTAssertFalse(try PGN.parse("1. e4 e5 1-0\n").hasMoreGames)
    }

    func testPGNWithCommentsVariationsAndFEN() throws {
        let text = """
        [Event "Demo"]
        [FEN "4k3/P7/8/8/8/8/8/4K3 w - - 0 1"]

        1. a8=Q+ {promotes (nicely)} (1. Kd2 Kd7 (1... Ke7)) 1... Kd7 $1 2.Qb7+! ; end of line
        *
        """
        let parsed = try PGN.parse(text)
        XCTAssertEqual(parsed.game.moves.map(\.san), ["a8=Q+", "Kd7", "Qb7+"])
        XCTAssertTrue(PGN.export(parsed.game).contains("[SetUp \"1\"]"))
        XCTAssertThrowsError(try PGN.parse("1. e4 e5 2. Ke3 *")) { XCTAssertEqual($0 as? PGNError, .illegalMove("Ke3", ply: 2)) }
        XCTAssertThrowsError(try PGN.parse("1. e4 {open"))
    }

    func testBranchKeepsPrefix() {
        var game = Game()
        for san in ["f3", "e5", "g4", "Qh4#"] { game.play(san: san) }
        let branch = game.truncated(to: 2)
        XCTAssertEqual(branch.moves.map(\.san), ["f3", "e5"])
        XCTAssertNil(branch.outcome)
        XCTAssertEqual(game.truncated(to: 4).outcome?.reason, .checkmate)
    }
}
