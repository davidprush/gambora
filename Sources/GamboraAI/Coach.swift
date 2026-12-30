import Foundation
import GamboraCore

/// Coach mode for local games.
public enum CoachMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case quiet
    case guided

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .quiet: return "Quiet"
        case .guided: return "Guided"
        }
    }

    public var detail: String {
        switch self {
        case .off: return "No coaching messages during play."
        case .quiet: return "Labels moves after they are played without interrupting."
        case .guided: return "Pauses before serious blunders and suggests safer ideas."
        }
    }
}

/// Move quality classification derived strictly from engine centipawn loss and mate swings.
public enum MoveQuality: String, Codable, Equatable, Sendable {
    case brilliant
    case good
    case inaccuracy
    case mistake
    case blunder

    public var symbol: String {
        switch self {
        case .brilliant: return "!!"
        case .good: return "!"
        case .inaccuracy: return "?!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }

    public var label: String {
        switch self {
        case .brilliant: return "Strong move"
        case .good: return "Good move"
        case .inaccuracy: return "Inaccuracy"
        case .mistake: return "Mistake"
        case .blunder: return "Blunder"
        }
    }
}

/// Non-interactive board annotation rendered on top of squares.
public struct BoardAnnotation: Equatable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable {
        case riskyMove
        case suggestedMove
        case keyPiece
    }

    public let from: Square
    public let to: Square
    public let kind: Kind
    public let badge: String?

    public init(from: Square, to: Square, kind: Kind, badge: String? = nil) {
        self.from = from
        self.to = to
        self.kind = kind
        self.badge = badge
    }
}

/// Real engine-analysis verdict for a candidate or played move. Every fact comes from ChessAI search + Position.
public struct CoachVerdict: Equatable, Sendable {
    public let move: Move
    public let san: String
    public let quality: MoveQuality
    /// Positive centipawn loss relative to the engine's best move from the same position.
    public let centipawnLoss: Int
    /// True when the candidate move allows a forced mate that the best move avoided.
    public let allowsForcedMate: Bool
    public let bestMove: Move
    public let bestSAN: String
    /// The opponent's best reply after the candidate move, found by engine search.
    public let refutationSAN: String?
    public let refutationMove: Move?
    /// White-positive scores from the engine.
    public let bestScore: Int
    public let playedScore: Int
    public let motif: Hint.Motif
    public let headline: String
    public let explanation: String
    public let suggestionTitle: String
    public let suggestionDetail: String
    /// True when Guided mode should hold the move before committing.
    public let shouldHold: Bool
    public let annotations: [BoardAnnotation]
}

/// Deterministic, engine-backed coach. Never uses canned text or language models.
public final class CoachEngine: @unchecked Sendable {
    private let ai: ChessAI

    public init(tableBits: Int = 16) {
        ai = ChessAI(tableBits: tableBits)
    }

    /// Evaluates `move` in `position` using real fixed-node engine search (~60k best, ~40k after candidate).
    public func evaluate(
        move: Move,
        in position: Position,
        history: [UInt64] = [],
        mode: CoachMode,
        bestNodes: Int = 60_000,
        candidateNodes: Int = 40_000,
        stop: StopFlag? = nil
    ) -> CoachVerdict? {
        guard mode != .off, position.legalMoves().contains(move) else { return nil }
        guard let bestResult = ai.analyse(position, history: history, nodes: bestNodes, stop: stop) else { return nil }
        if stop?.isRaised == true { return nil }

        let us = position.sideToMove
        let sign = us == .white ? 1 : -1
        let san = position.san(move)
        let bestSAN = position.san(bestResult.move)
        let afterCandidate = position.making(move)
        let bestHint = Hint(position: position, result: bestResult)

        let playedScoreWhite: Int
        let refutationMove: Move?
        let refutationSAN: String?

        if move == bestResult.move {
            playedScoreWhite = bestResult.score
            refutationMove = bestResult.line.count > 1 ? bestResult.line[1] : nil
            refutationSAN = refutationMove.flatMap { afterCandidate.legalMoves().contains($0) ? afterCandidate.san($0) : nil }
        } else if afterCandidate.legalMoves().isEmpty {
            if afterCandidate.isCheck {
                // Candidate delivers immediate checkmate!
                playedScoreWhite = us == .white ? 29_999 : -29_999
            } else {
                // Candidate causes stalemate.
                playedScoreWhite = 0
            }
            refutationMove = nil
            refutationSAN = nil
        } else {
            var nextHistory = history
            nextHistory.append(position.key)
            guard let afterResult = ai.analyse(afterCandidate, history: nextHistory, nodes: candidateNodes, stop: stop) else { return nil }
            if stop?.isRaised == true { return nil }
            playedScoreWhite = afterResult.score
            refutationMove = afterResult.move
            refutationSAN = afterCandidate.legalMoves().contains(afterResult.move) ? afterCandidate.san(afterResult.move) : nil
        }

        let bestForUs = bestResult.score * sign
        let playedForUs = playedScoreWhite * sign
        let rawLoss = max(0, bestForUs - playedForUs)

        let bestMateForThem = Searcher.mateDistance(-bestForUs)
        let playedMateForThem = Searcher.mateDistance(-playedForUs)
        let allowsForcedMate = (playedMateForThem != nil && (playedMateForThem ?? 0) > 0) && (bestMateForThem == nil)
        let missedForcedMate = (Searcher.mateDistance(bestForUs) != nil && (Searcher.mateDistance(bestForUs) ?? 0) > 0) && (Searcher.mateDistance(playedForUs) == nil)

        let quality: MoveQuality
        if move == bestResult.move || rawLoss <= 25 {
            quality = bestHint.swing >= 180 ? .brilliant : .good
        } else if allowsForcedMate || rawLoss >= 250 {
            quality = .blunder
        } else if missedForcedMate || rawLoss >= 120 {
            quality = .mistake
        } else if rawLoss >= 60 {
            quality = .inaccuracy
        } else {
            quality = .good
        }

        let shouldHold = mode == .guided && (rawLoss >= 250 || allowsForcedMate)

        // Build plain-language explanation strictly from real position facts and engine output.
        let (headline, explanation) = buildExplanation(
            move: move,
            san: san,
            position: position,
            afterCandidate: afterCandidate,
            quality: quality,
            loss: rawLoss,
            allowsForcedMate: allowsForcedMate,
            mateDistanceForThem: playedMateForThem,
            refutationMove: refutationMove,
            refutationSAN: refutationSAN,
            bestSAN: bestSAN,
            bestHint: bestHint
        )

        let suggestionTitle = bestHint.headline
        let suggestionDetail = bestHint.detail

        var annotations: [BoardAnnotation] = []
        if quality == .blunder || quality == .mistake {
            annotations.append(BoardAnnotation(from: move.from, to: move.to, kind: .riskyMove, badge: quality.symbol))
            if bestResult.move != move {
                annotations.append(BoardAnnotation(from: bestResult.move.from, to: bestResult.move.to, kind: .suggestedMove, badge: "!"))
            }
        } else if quality == .brilliant || quality == .good {
            annotations.append(BoardAnnotation(from: move.from, to: move.to, kind: .suggestedMove, badge: quality.symbol))
        }

        return CoachVerdict(
            move: move,
            san: san,
            quality: quality,
            centipawnLoss: rawLoss,
            allowsForcedMate: allowsForcedMate,
            bestMove: bestResult.move,
            bestSAN: bestSAN,
            refutationSAN: refutationSAN,
            refutationMove: refutationMove,
            bestScore: bestResult.score,
            playedScore: playedScoreWhite,
            motif: bestHint.motif,
            headline: headline,
            explanation: explanation,
            suggestionTitle: suggestionTitle,
            suggestionDetail: suggestionDetail,
            shouldHold: shouldHold,
            annotations: annotations
        )
    }

    private func buildExplanation(
        move: Move,
        san: String,
        position: Position,
        afterCandidate: Position,
        quality: MoveQuality,
        loss: Int,
        allowsForcedMate: Bool,
        mateDistanceForThem: Int?,
        refutationMove: Move?,
        refutationSAN: String?,
        bestSAN: String,
        bestHint: Hint
    ) -> (String, String) {
        let pieceName = position.piece(at: move.from)?.kind.name.lowercased() ?? "piece"
        let destName = Squares.name(move.to)
        let pawns = String(format: "%.1f", Double(loss) / 100.0)

        if allowsForcedMate, let dist = mateDistanceForThem {
            let reply = refutationSAN.map { " starting with \($0)" } ?? ""
            return (
                "Watch out — \(san) allows checkmate in \(dist).",
                "After \(san), your opponent has a forced checkmate in \(dist)\(reply). \(bestSAN) keeps your king safe."
            )
        }

        switch quality {
        case .blunder:
            if let refMove = refutationMove, let refSAN = refutationSAN {
                if refMove.isCapture, let victim = afterCandidate.piece(at: refMove.to) {
                    let victimSquare = Squares.name(refMove.to)
                    return (
                        "Look again before playing \(san).",
                        "\(san) leaves your \(victim.kind.name.lowercased()) on \(victimSquare) vulnerable: the engine finds \(refSAN) (losing about \(pawns) pawns of value)."
                    )
                }
                return (
                    "Look again before playing \(san).",
                    "After \(san), your opponent can answer with \(refSAN), costing about \(pawns) pawns compared to \(bestSAN)."
                )
            }
            return (
                "Look again before playing \(san).",
                "\(san) drops about \(pawns) pawns of evaluation compared to \(bestSAN)."
            )
        case .mistake:
            let reply = refutationSAN.map { " Opponent can reply \($0)." } ?? ""
            return (
                "\(san) misses a stronger option.",
                "Moving your \(pieceName) to \(destName) gives up about \(pawns) pawns.\(reply) Engine prefers \(bestSAN)."
            )
        case .inaccuracy:
            return (
                "\(san) is playable, with a slight edge missed.",
                "The engine preferred \(bestSAN) by about \(pawns) pawns."
            )
        case .brilliant:
            return (
                "\(san) — strong move!",
                bestHint.detail
            )
        case .good:
            if move == bestHint.move {
                return (
                    "\(san) matches the engine's top choice.",
                    bestHint.detail
                )
            }
            return (
                "\(san) is a solid move.",
                "Moving the \(pieceName) to \(destName) stays right with the engine's evaluation."
            )
        }
    }
}
