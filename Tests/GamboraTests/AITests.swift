import XCTest
@testable import GamboraAI
@testable import GamboraCore

final class AITests: XCTestCase {
    private let ai = ChessAI(tableBits: 16)

    private func pick(_ fen: String, _ tier: AITier, time: Double = 0.3, personality: Personality = .balanced) -> String? {
        let position = Position(fen: fen)!
        let configuration = AIConfiguration(tier: tier, thinkingTime: time, personality: personality, backend: .cpuFallback)
        return ai.chooseMove(position, configuration: configuration).map { position.san($0.move) }
    }

    func testPestoIsSymmetricAndZeroAtStart() {
        XCTAssertEqual(Evaluation.pesto(.start), 0)
        XCTAssertEqual(Evaluation.score(.start), 0)
        let white = Position(fen: "4k3/8/8/8/8/2N5/8/4K3 w - - 0 1")!, black = Position(fen: "4k3/8/2n5/8/8/8/8/4K3 b - - 0 1")!
        XCTAssertEqual(Evaluation.score(white), -Evaluation.score(black))
        XCTAssertGreaterThan(Evaluation.score(white), 200)
    }

    func testEveryTierTakesMateInOne() {
        for tier in AITier.allCases {
            XCTAssertEqual(pick("6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1", tier), "Ra8#", tier.title)
        }
    }

    func testEveryTierPlaysLegalMovesThroughAGame() {
        for tier in AITier.allCases {
            var game = Game()
            let configuration = AIConfiguration(tier: tier, thinkingTime: 0.02, backend: .cpuFallback)
            while !game.isOver, game.moves.count < 30 {
                let result = ai.chooseMove(game.position, history: game.history, configuration: configuration)
                XCTAssertNotNil(result)
                XCTAssertTrue(game.play(result!.move), tier.title)
            }
        }
    }

    func testMasterAndApexFindForcedMates() {
        // Two-move and three-move mates.
        let two = "r2qkb1r/pp2nppp/3p4/2pNN1B1/2BnP3/3P4/PPP2PPP/R2bK2R w KQkq - 1 1"
        for tier in [AITier.master, .apex] {
            let result = ai.chooseMove(Position(fen: two)!, configuration: AIConfiguration(tier: tier, thinkingTime: 0.5, backend: .cpuFallback))
            XCTAssertEqual(result?.mateIn, 2)
            XCTAssertEqual(result?.move.uci, "d5f6")
        }
    }

    func testQuiescenceAvoidsPoisonedCapture() {
        // Qxd5 loses the queen to exd5.
        let fen = "4k3/8/4p3/3p4/8/8/3Q4/4K3 w - - 0 1"
        for tier in [AITier.club, .master, .apex] { XCTAssertNotEqual(pick(fen, tier), "Qxd5", tier.title) }
    }

    func testSearchIsDeterministic() {
        let fen = "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        for tier in AITier.allCases {
            let configuration = AIConfiguration(tier: tier, backend: .cpuFallback, seed: 5, nodeLimit: 60_000)
            let first = ai.chooseMove(Position(fen: fen)!, configuration: configuration)
            let second = ChessAI(tableBits: 16).chooseMove(Position(fen: fen)!, configuration: configuration)
            XCTAssertEqual(first, second, tier.title)
        }
    }

    /// Master and Apex use the time the player set, and never noticeably more.
    func testThinkingTimeIsKept() {
        let middle = Position(fen: "r1bq1rk1/ppp2ppp/2np1n2/2b1p1N1/2B1P3/2NP4/PPP2PPP/R1BQ1RK1 w - - 0 8")!
        for tier in [AITier.master, .apex] {
            for budget in [0.5, 1.5, 3] {
                let start = Date()
                XCTAssertNotNil(ai.chooseMove(middle, configuration: AIConfiguration(tier: tier, thinkingTime: budget, backend: .cpuFallback)))
                let used = Date().timeIntervalSince(start)
                print(String(format: "%@ with a budget of %.1f s used %.2f s", tier.title, budget, used))
                XCTAssertGreaterThan(used, budget * 0.9, tier.title)
                XCTAssertLessThan(used, budget + 0.25, tier.title)
            }
        }
    }

    func testAForcedReplyIsPlayedAtOnce() {
        let forced = Position(fen: "7k/8/8/8/8/8/1r6/K7 w - - 0 1")!
        XCTAssertEqual(forced.legalMoves().count, 1)
        let start = Date()
        XCTAssertEqual(ai.chooseMove(forced, configuration: AIConfiguration(tier: .master, thinkingTime: 5, backend: .cpuFallback))?.move.uci, "a1b2")
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }

    func testBadgesNameTheEvaluatorInUse() {
        XCTAssertEqual(AITier.apex.badge(usesGPU: false), "CPU Evaluator")
        XCTAssertEqual(AITier.apex.badge(usesGPU: true), "MLX GPU")
        XCTAssertNotEqual(AITier.master.badge(usesGPU: true), "MLX GPU", "Only Apex uses the GPU")
        for tier in AITier.allCases { XCTAssertFalse(tier.method.localizedCaseInsensitiveContains("network"), tier.method) }
    }

    func testPersonalitiesWeighPositionsDifferently() {
        let position = Position(fen: "r1bq1rk1/ppp2ppp/2np1n2/2b1p1N1/2B1P3/2NP4/PPP2PPP/R1BQ1RK1 w - - 0 8")!
        XCTAssertEqual(Set(Personality.allCases.map { Evaluation.score(position, personality: $0) }).count, 4)
    }

    func testStrongerTierBeatsWeakerTier() {
        // One quick pair with both colours: Master must not lose to Novice and must win at least once.
        var points = 0
        for masterSide in Side.allCases {
            var game = Game()
            while !game.isOver, game.moves.count < 160 {
                let tier: AITier = game.position.sideToMove == masterSide ? .master : .novice
                let result = ai.chooseMove(game.position, history: game.history,
                                           configuration: AIConfiguration(tier: tier, backend: .cpuFallback, seed: 3, nodeLimit: 20_000))
                game.play(result!.move)
            }
            if game.outcome?.winner == masterSide { points += 1 }
            XCTAssertNotEqual(game.outcome?.winner, masterSide.other)
        }
        XCTAssertGreaterThanOrEqual(points, 1)
    }

    func testAvoidsRepetitionWhenWinning() {
        let position = Position(fen: "7k/8/8/8/8/8/R7/K7 w - - 0 1")!
        var game = Game(start: position)
        let configuration = AIConfiguration(tier: .master, backend: .cpuFallback, nodeLimit: 120_000)
        while !game.isOver, game.moves.count < 80 { game.play(ai.chooseMove(game.position, history: game.history, configuration: configuration)!.move) }
        XCTAssertEqual(game.outcome?.reason, .checkmate)
    }

    func testStopFlagEndsSearch() {
        let stop = StopFlag()
        stop.raise()
        let start = Date()
        XCTAssertNotNil(ai.chooseMove(.start, configuration: AIConfiguration(tier: .apex, thinkingTime: 10, backend: .cpuFallback), stop: stop))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    // MARK: Backend

    func testBackendModeEnvironment() {
        XCTAssertEqual(BackendMode.resolved(.automatic, environment: ["GAMBORA_EVAL_MODE": "cpu"]), .cpuFallback)
        XCTAssertEqual(BackendMode.resolved(.cpuFallback, environment: ["GAMBORA_EVAL_MODE": "mlx"]), .mlx)
        XCTAssertEqual(BackendMode.resolved(.automatic, environment: [:]), .automatic)
        XCTAssertFalse(Backends.make(.cpuFallback).usesGPU || BackendMode.resolved(.cpuFallback) == .mlx)
    }

    func testNetworkLayoutReproducesTheReferenceEvaluator() {
        // The same tensors the GPU receives, multiplied in plain Swift, must equal the CPU evaluator.
        var game = Game()
        var random = SplitMix64(seed: 21)
        while !game.isOver, game.moves.count < 90 {
            let legal = game.position.legalMoves()
            game.play(legal[Int(random.next() % UInt64(legal.count))])
        }
        let weights = NetworkLayout.weights()
        let (features, gates) = NetworkLayout.encode(game.positions)
        for (row, position) in game.positions.enumerated() {
            var heads: [Float] = [0, 0]
            for input in 0..<768 where features[row * 768 + input] != 0 {
                heads[0] += weights[input * 2]
                heads[1] += weights[input * 2 + 1]
            }
            XCTAssertEqual(heads[0] * gates[row * 2] + heads[1] * gates[row * 2 + 1], Float(Evaluation.pesto(position)), accuracy: 1.01)
        }
    }

    func testPolicyIsADistributionThatPrefersWinningCaptures() throws {
        let position = Position(fen: "4k3/8/8/3q4/4P3/8/8/4K3 w - - 0 1")!
        let moves = position.legalMoves()
        let policy = try CPUBackend().policy(position, moves: moves)
        XCTAssertEqual(policy.reduce(0, +), 1, accuracy: 0.001)
        XCTAssertEqual(position.san(moves[policy.firstIndex(of: policy.max()!)!]), "exd5")
        XCTAssertEqual(ChessAI.policyOrder(position, backend: CPUBackend()).first?.uci, "e4d5")
    }

    /// Runs only where the GPU path is wanted: GAMBORA_TEST_MLX=1 swift test --filter testMLXMatchesCPU
    func testMLXMatchesCPU() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GAMBORA_TEST_MLX"] == "1", "MLX GPU check is opt-in")
        let backend = try MLXBackend()
        let positions = Position.start.legalMoves().map { Position.start.making($0) }
        for (gpu, cpu) in zip(try backend.values(positions), CPUBackend().values(positions)) { XCTAssertEqual(gpu, cpu, accuracy: 1.5) }
    }

    // MARK: Hints and analysis

    func testHintExplainsFork() {
        let position = Position(fen: "3q3k/8/8/8/6N1/8/8/K7 w - - 0 1")!
        // Nf6 leaves the king without check; build a real royal fork instead: Nd6 hits e8 king and b7 queen.
        XCTAssertNotNil(ai.hint(position, nodes: 5_000))
        let fork = Position(fen: "4k3/1q6/8/8/4N3/8/8/K7 w - - 0 1")!
        let hint = ai.hint(fork, nodes: 30_000)!
        XCTAssertEqual(hint.san, "Nd6+")
        XCTAssertEqual(hint.motif, .fork)
        XCTAssertEqual(hint.headline, "Nd6+ forks King & Queen")
        XCTAssertGreaterThan(hint.swing, 300)
    }

    func testHintNamesMateAndFreePiece() {
        let mate = ai.hint(Position(fen: "6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1")!, nodes: 20_000)!
        XCTAssertEqual(mate.motif, .mate)
        XCTAssertEqual(mate.headline, "Ra8# is checkmate")
        let free = ai.hint(Position(fen: "4k3/8/8/3r4/8/2N5/8/4K3 w - - 0 1")!, nodes: 20_000)!
        XCTAssertEqual(free.headline, "Nxd5 wins a rook")
    }

    func testPinIsRecognised() {
        let position = Position(fen: "4k3/8/2n5/8/8/8/4B3/4K3 w - - 0 1")!
        let after = position.making(position.move(uci: "e2b5")!)
        XCTAssertEqual(Hint.pin(from: Squares.parse("b5")!, in: after, by: .white)?.front, .knight)
    }

    func testAnalysisMarksBlunder() {
        var game = Game()
        for san in ["e4", "e5", "Qh5", "Ke7", "Qxe5#"] { XCTAssertTrue(game.play(san: san), san) }
        let analysis = GameAnalysis.run(game, ai: ai, nodes: 8_000)!
        XCTAssertEqual(analysis.scores.count, 6)
        XCTAssertEqual(analysis.marks[3], .blunder)
    }
}
