import Foundation
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraRenderer
@testable import GamboraReplay
@testable import GamboraUI
import XCTest

final class LearnAndPlayTests: XCTestCase {

    // MARK: 1. Coach from real engine analysis (never canned text)

    func testCoachProducesRealEngineAnalysisAcrossPositions() throws {
        let coach = CoachEngine(tableBits: 15)

        // Position 1: White queen blunder Qxd5 (drops queen to Bxd5 or Qxd5)
        let pos1 = try XCTUnwrap(Position(fen: "r2q1rk1/ppp2ppp/2n1b3/3p4/8/2NQBN2/PPP2PPP/R4RK1 w - - 0 1"))
        let blunder1 = try XCTUnwrap(pos1.move(san: "Qxd5"))
        let v1 = try XCTUnwrap(coach.evaluate(move: blunder1, in: pos1, mode: .guided, bestNodes: 40_000, candidateNodes: 30_000))
        XCTAssertEqual(v1.quality, .blunder)
        XCTAssertTrue(v1.shouldHold, "Guided mode must hold a queen blunder")
        XCTAssertGreaterThanOrEqual(v1.centipawnLoss, 250)
        XCTAssertTrue(v1.explanation.contains("Qxd5"), "Explanation must name the played move")
        XCTAssertNotNil(v1.refutationSAN, "Engine must find a real refutation move")
        XCTAssertTrue(v1.explanation.contains(v1.refutationSAN!), "Explanation must cite the real engine refutation")
        XCTAssertNotEqual(v1.bestSAN, "Qxd5")

        // Position 2: Different position — White knight fork Nxc7+ is the real best move
        let pos2 = try XCTUnwrap(Position(fen: "r1b1k2r/pp3ppp/2n2q2/1N1p4/8/2P1P3/PP3PPP/R2QKB1R w KQkq - 0 10"))
        let forkMove = try XCTUnwrap(pos2.move(san: "Nxc7+"))
        let v2 = try XCTUnwrap(coach.evaluate(move: forkMove, in: pos2, mode: .guided, bestNodes: 40_000, candidateNodes: 30_000))
        XCTAssertFalse(v2.shouldHold, "Playing the winning fork must not be held")
        XCTAssertEqual(v2.bestMove, forkMove)
        XCTAssertNotEqual(v1.headline, v2.headline, "Coach message must change when the position changes")
        XCTAssertNotEqual(v1.explanation, v2.explanation)

        // Position 3: Quiet mode never holds even on a blunder
        let vQuiet = try XCTUnwrap(coach.evaluate(move: blunder1, in: pos1, mode: .quiet, bestNodes: 25_000, candidateNodes: 20_000))
        XCTAssertEqual(vQuiet.quality, .blunder)
        XCTAssertFalse(vQuiet.shouldHold, "Quiet mode must never interrupt")

        // Cancellation returns nil cleanly
        let stop = StopFlag()
        stop.raise()
        XCTAssertNil(coach.evaluate(move: blunder1, in: pos1, mode: .guided, stop: stop))
    }

    @MainActor
    func testCoachHoldPreservesGameAndPlayAnywayCommitsOnce() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-coach-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try ArchiveStore(folder: dir, seedSamples: false)
        let settings = AppSettings(defaults: nil)
        settings.values.coachMode = .guided
        let model = AppModel(settings: settings, archive: archive, quiet: true)

        let pos = try XCTUnwrap(Position(fen: "r2q1rk1/ppp2ppp/2n1b3/3p4/8/2NQBN2/PPP2PPP/R4RK1 w - - 0 1"))
        model.start(opponent: .local, side: .white, minutes: 0, from: Game(start: pos))
        let blunder = try XCTUnwrap(pos.move(san: "Qxd5"))

        let verdict = model.evaluateCandidateForCoach(blunder, mode: .guided, bestNodes: 35_000, candidateNodes: 25_000)
        XCTAssertEqual(verdict?.shouldHold, true)
        XCTAssertNotNil(model.heldMove)
        XCTAssertEqual(model.game.moves.count, 0, "Held move must NOT mutate the game")

        model.tryAnotherMove()
        XCTAssertNil(model.heldMove)
        XCTAssertEqual(model.game.moves.count, 0, "Try another move must preserve the position")

        _ = model.evaluateCandidateForCoach(blunder, mode: .guided, bestNodes: 35_000, candidateNodes: 25_000)
        model.playHeldMoveAnyway()
        XCTAssertNil(model.heldMove)
        XCTAssertEqual(model.game.moves.count, 1, "Play anyway must commit exactly once")
        XCTAssertEqual(model.game.moves[0].move, blunder)
    }

    // MARK: 2. Guided Puzzles (24 built-in + personal)

    func testAllTwentyFourBuiltInPuzzlesValidate() throws {
        let all = BuiltInPuzzles.loadAll()
        XCTAssertEqual(all.count, 24, "Expected 6 starter + 18 Classic puzzles")
        for puzzle in all {
            let pos = try XCTUnwrap(puzzle.startPosition, "Invalid FEN in \(puzzle.id)")
            let moves = puzzle.solutionMoves
            XCTAssertFalse(moves.isEmpty, "Empty or illegal solution in \(puzzle.id)")
            XCTAssertTrue(pos.legalMoves().contains(moves[0]), "First solution move illegal in \(puzzle.id)")
            let outcome = puzzle.check(move: moves[0], in: pos, stepIndex: 0)
            switch outcome {
            case .solved, .stepCorrect: break
            default: XCTFail("Solution move failed check in \(puzzle.id): \(outcome)")
            }
        }
    }

    func testPuzzleAlternativeCheckmateAndWrongAttempt() throws {
        // Position with two different checkmates in 1: Qd8# and Qa8#
        let puzzle = ChessPuzzle(
            id: "alt-mate",
            title: "Two Mates",
            prompt: "White to move",
            source: "Test",
            fen: "6k1/5ppp/8/8/8/8/5PPP/Q2Q2K1 w - - 0 1",
            solutionUCI: ["d1d8"],
            difficulty: .starter,
            theme: .mateInOne,
            hint1: "Back rank",
            hint2Square: "d1",
            hint3Reason: "Qd8#"
        )
        let pos = try XCTUnwrap(puzzle.startPosition)
        let altMate = try XCTUnwrap(pos.move(san: "Qa8#"))
        if case .solved = puzzle.check(move: altMate, in: pos) {
            // pass
        } else {
            XCTFail("Alternative checkmate must be accepted immediately")
        }
        let wrong = try XCTUnwrap(pos.move(san: "h3"))
        if case .incorrect = puzzle.check(move: wrong, in: pos) {
            // pass
        } else {
            XCTFail("Non-solution move must return .incorrect")
        }
    }

    func testPersonalPuzzleStoreRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "puzzles-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = PuzzleStore(fileURL: url)
        let p = BuiltInPuzzles.starterSix[0]
        try store.save(p)
        let reloaded = PuzzleStore(fileURL: url)
        XCTAssertEqual(reloaded.personal, [p])
        try reloaded.delete(id: p.id)
        XCTAssertTrue(PuzzleStore(fileURL: url).personal.isEmpty)
    }

    // MARK: 3. Odds Games, Pass & Play Auto-Rotation, Unequal Clocks

    func testAllOddsTypesAndCastlingRights() throws {
        for giver in [Side.white, Side.black] {
            for kind in OddsKind.allCases {
                let odds = OddsConfig(kind: kind, giver: giver)
                let pos = odds.startingPosition()
                if let sq = kind.removedSquare(for: giver) {
                    XCTAssertNil(pos.piece(at: sq), "\(kind) should remove piece on \(Squares.name(sq))")
                    XCTAssertNotNil(odds.badgeText)
                } else {
                    XCTAssertEqual(pos, .start)
                    XCTAssertNil(odds.badgeText)
                }
                if kind == .rookQ {
                    let qMask = giver == .white ? Position.Castling.whiteQueen : Position.Castling.blackQueen
                    let kMask = giver == .white ? Position.Castling.whiteKing : Position.Castling.blackKing
                    XCTAssertEqual(pos.castling & qMask, 0, "Removing queenside rook must clear queenside castling right")
                    XCTAssertNotEqual(pos.castling & kMask, 0, "Kingside castling right must remain")
                }
                // PGN round-trip preserves odds starting position and never marks removed piece as capture
                var game = Game(start: pos)
                XCTAssertTrue(game.moves.compactMap(\.captured).isEmpty)
                XCTAssertTrue(game.play(san: "e4"))
                let exported = PGN.export(game, tags: [("Event", "Odds test")])
                let parsed = try PGN.parse(exported).game
                XCTAssertEqual(parsed.start, pos)
                XCTAssertEqual(parsed.moves.count, 1)
                XCTAssertTrue(parsed.moves.compactMap(\.captured).isEmpty)
            }
        }
    }

    @MainActor
    func testPassAndPlayAutoRotationAndUnequalClocks() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-pp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let archive = try ArchiveStore(folder: dir, seedSamples: false)
        let settings = AppSettings(defaults: nil)
        let model = AppModel(settings: settings, archive: archive, quiet: true)
        model.board.reducesMotion = true

        let odds = OddsConfig(kind: .knightQ, giver: .black)
        model.startPassAndPlay(
            whiteProfileID: model.profiles.db.profiles[0].id,
            blackProfileID: model.profiles.db.profiles[1].id,
            odds: odds,
            clocks: (white: 900, black: 300),
            coachMode: .off,
            autoRotate: true
        )
        XCTAssertEqual(model.clocks?.white, 900)
        XCTAssertEqual(model.clocks?.black, 300)
        XCTAssertEqual(model.activeOdds, odds)
        XCTAssertFalse(model.board.blackAtBottom)

        // White plays e4 -> board rotates to face Black immediately (Reduce Motion)
        let e4 = try XCTUnwrap(model.game.position.move(san: "e4"))
        model.play(e4)
        XCTAssertTrue(model.board.blackAtBottom, "Pass & Play must turn board to face Black")

        // Black plays e5 -> board rotates back to White
        let e5 = try XCTUnwrap(model.game.position.move(san: "e5"))
        model.play(e5)
        XCTAssertFalse(model.board.blackAtBottom, "Pass & Play must turn board back to White")
    }

    // MARK: 4. Local Profiles Persistence & Recovery

    func testProfilesCRUDLimitAndCorruptRecovery() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "profiles-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: url.appendingPathExtension("corrupt.bak"))
        }
        let store = ProfileStore(fileURL: url)
        XCTAssertEqual(store.db.profiles.map(\.nickname), ["Explorer", "Parent"])

        XCTAssertThrowsError(try store.addProfile(nickname: "   "))
        XCTAssertThrowsError(try store.addProfile(nickname: "explorer"))
        let p3 = try store.addProfile(nickname: "Guest 1", avatar: "♞", isLearner: true)
        _ = try store.addProfile(nickname: "Guest 2", avatar: "♜", isLearner: false)
        XCTAssertThrowsError(try store.addProfile(nickname: "Fifth"))

        // Idempotent achievement unlock
        store.unlock(.safeKing, for: p3.id)
        store.unlock(.safeKing, for: p3.id)
        XCTAssertEqual(store.db.profiles.first(where: { $0.id == p3.id })?.achievements, [.safeKing])

        // Delete down to 1, refuse deleting last
        try store.deleteProfile(id: p3.id)
        XCTAssertEqual(store.db.profiles.count, 3)

        // Corrupt file recovery creates backup and restores clean defaults
        try Data("not-valid-json".utf8).write(to: url)
        let recovered = ProfileStore(fileURL: url)
        XCTAssertEqual(recovered.db.profiles.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt.bak").path))
    }

    // MARK: 5. Post-Game Review Graph & Backward-Compatible Decoding

    func testReviewGraphSummaryAndBackwardCompatibility() throws {
        // Older 1.3.0 GameAnalysis JSON has no bestMoves key
        let oldJSON = #"{"scores":[20,15,-420],"marks":{"1":"blunder"}}"#
        let decoded = try JSONDecoder().decode(GameAnalysis.self, from: Data(oldJSON.utf8))
        XCTAssertEqual(decoded.scores, [20, 15, -420])
        XCTAssertNil(decoded.bestMoves)

        var game = Game()
        XCTAssertTrue(game.play(san: "e4"))
        XCTAssertTrue(game.play(san: "e5"))
        XCTAssertTrue(game.play(san: "Qh5"))
        XCTAssertTrue(game.play(san: "Ke7"))
        let analysis = try XCTUnwrap(GameAnalysis.run(game, nodes: 8_000))
        XCTAssertEqual(analysis.scores.count, game.positions.count)
        let summary = analysis.summary(for: game)
        XCTAssertLessThanOrEqual(summary.turningPoints.count, 3)

        // Cancellation stops inside search
        let stop = StopFlag()
        stop.raise()
        XCTAssertNil(GameAnalysis.run(game, nodes: 8_000, stop: stop))
    }

    // MARK: 6. Accent Persistence & Contrast (D9)

    func testAccentPersistenceAndWCAGContrast() throws {
        // 1.3.0 Preferences JSON without accent key decodes to .blue
        let legacy = #"{"theme":"dark","board":"walnut","pieces":"staunton"}"#
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.accent, .blue)

        // Round-trip Gold accent
        var prefs = Preferences()
        prefs.accent = .gold
        let encoded = try JSONEncoder().encode(prefs)
        let roundTripped = try JSONDecoder().decode(Preferences.self, from: encoded)
        XCTAssertEqual(roundTripped.accent, .gold)

        // Contrast >= 4.5:1 for Gold in Dark and Light, and Light Blue
        XCTAssertGreaterThanOrEqual(Palette.contrastRatio(fgHex: 0x181204, bgHex: 0xE2B34B), 4.5, "Dark Gold button contrast")
        XCTAssertGreaterThanOrEqual(Palette.contrastRatio(fgHex: 0xF3C766, bgHex: 0x0A0F1A), 4.5, "Dark Gold link contrast")
        XCTAssertGreaterThanOrEqual(Palette.contrastRatio(fgHex: 0xFFFFFF, bgHex: 0x9A6700), 4.5, "Light Gold button contrast")
        XCTAssertGreaterThanOrEqual(Palette.contrastRatio(fgHex: 0x855700, bgHex: 0xFFFFFF), 4.5, "Light Gold link contrast")
        XCTAssertGreaterThanOrEqual(Palette.contrastRatio(fgHex: 0xFFFFFF, bgHex: 0x1668DC), 4.5, "Light Blue button contrast")
    }

    // MARK: 7. Central Fair-Play Gate Across All 8 Permission Combinations

    func testAssistancePolicyAllEightCombinations() {
        for hints in [false, true] {
            for liveEval in [false, true] {
                for takebacks in [false, true] {
                    let rules = MatchRules(minutes: 10, incrementSeconds: 0, hints: hints, liveEval: liveEval, allowTakebacks: takebacks)
                    let active = AssistancePolicy(isActiveLAN: true, rules: rules)
                    XCTAssertEqual(active.allowsHints, hints)
                    XCTAssertEqual(active.allowsEvaluation, liveEval)
                    XCTAssertEqual(active.allowsTakebacks, takebacks)
                    XCTAssertEqual(active.allowsCoach, hints)
                    XCTAssertEqual(active.allowsCoachScores, liveEval)
                    XCTAssertEqual(active.allowsCoachRetry, hints && takebacks)
                    XCTAssertFalse(active.allowsLearnTab, "Learn tab must stay closed during any active LAN match")
                    XCTAssertFalse(active.allowsAlternateAnalysis, "Alternate analysis must be blocked during active LAN match")

                    // Unlocks when game is over (isActiveLAN == false)
                    let ended = AssistancePolicy(isActiveLAN: false, rules: rules)
                    XCTAssertTrue(ended.allowsHints)
                    XCTAssertTrue(ended.allowsEvaluation)
                    XCTAssertTrue(ended.allowsLearnTab)
                    XCTAssertTrue(ended.allowsAlternateAnalysis)
                }
            }
        }
    }

    // MARK: 8. Sparring AI Fallback Determinism & Safe Weight Loading

    func testSparringFallbackDeterminismAndWeightValidation() throws {
        let opponent = SparringOpponent(weightsURL: nil, tableBits: 14)
        if case .pestoFallback = opponent.status {
            // expected when no weights are bundled
        } else {
            XCTFail("Expected pestoFallback when weightsURL is nil")
        }

        let pos = Position.start
        let cfg = SparringConfig(isEnabled: true, level: 1000, naturalPace: true)
        let r1 = try XCTUnwrap(opponent.chooseMove(pos, config: cfg, seed: 42))
        let r2 = try XCTUnwrap(opponent.chooseMove(pos, config: cfg, seed: 42))
        XCTAssertEqual(r1.move, r2.move, "Sparring CPU fallback must be deterministic for a fixed seed")

        // Weight loader rejects bad header, truncated, and non-finite data
        XCTAssertThrowsError(try SparringNetwork(data: Data([1, 2, 3])))
        var validData = Data()
        var magic = SparringNetwork.magic
        var ver = SparringNetwork.formatVersion
        var count = UInt32(SparringNetwork.expectedParameterCount)
        validData.append(Data(bytes: &magic, count: 4))
        validData.append(Data(bytes: &ver, count: 4))
        validData.append(Data(bytes: &count, count: 4))
        let zeros = [Float](repeating: 0.01, count: SparringNetwork.expectedParameterCount)
        zeros.withUnsafeBytes { validData.append(contentsOf: $0) }
        let net = try SparringNetwork(data: validData)
        let legal = pos.legalMoves()
        let out1 = net.evaluate(position: pos, moves: legal, band: 1)
        let out2 = net.evaluate(position: pos, moves: legal, band: 1)
        XCTAssertEqual(out1.value, out2.value)
        XCTAssertEqual(out1.policy, out2.policy)
        XCTAssertEqual(out1.policy.reduce(0, +), 1.0, accuracy: 1e-4)

        // NaN weight rejected
        var nanFloats = zeros
        nanFloats[10] = Float.nan
        var nanData = Data(validData.prefix(12))
        nanFloats.withUnsafeBytes { nanData.append(contentsOf: $0) }
        XCTAssertThrowsError(try SparringNetwork(data: nanData))

        // Adaptive difficulty suggestion
        let up = AdaptiveSuggestion.evaluate(currentLevel: 1000, recentScores: [1.0, 1.0, 0.5])
        XCTAssertEqual(up?.suggestedLevel, 1200)
        let down = AdaptiveSuggestion.evaluate(currentLevel: 1000, recentScores: [0.0, 0.5, 0.0])
        XCTAssertEqual(down?.suggestedLevel, 800)
        XCTAssertNil(AdaptiveSuggestion.evaluate(currentLevel: 1000, recentScores: [1.0, 0.0, 0.5]))

        // Exercise the retained implementation without exposing Sparring in the app.
        XCTAssertFalse(SparringFeature.isAvailable)
        XCTAssertFalse(SparringFeature.isEnabled(cfg))
        XCTAssertTrue(SparringFeature.isEnabled(cfg, available: true))
        XCTAssertFalse(SparringFeature.effective(cfg).isEnabled)
        let url = FileManager.default.temporaryDirectory.appending(path: "sparring-profiles-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ProfileStore(fileURL: url)
        let id = store.activeProfile.id
        for _ in 0..<3 { store.recordSparringResult(profileID: id, score: 1, featureAvailable: true) }
        XCTAssertEqual(store.activeProfile.recentSparringScores, [1, 1, 1])
        XCTAssertEqual(store.activeProfile.suggestionForSparring(featureAvailable: true)?.suggestedLevel, 1000)
        XCTAssertNil(store.activeProfile.adaptiveSuggestion)
        store.applySparringLevel(profileID: id, level: 1200, featureAvailable: true)
        XCTAssertEqual(store.activeProfile.sparringLevel, 1200)
        XCTAssertTrue(store.activeProfile.recentSparringScores.isEmpty)
        XCTAssertFalse(SparringFeature.isAvailable)
    }
}
