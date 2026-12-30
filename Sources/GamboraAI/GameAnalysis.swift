import Foundation
import GamboraCore

public enum MoveMark: String, Codable, Sendable, CaseIterable {
    case brilliant, best, mistake, blunder

    public var symbol: String {
        switch self {
        case .brilliant: return "!!"
        case .best: return "!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }
}

public struct ReviewTurningPoint: Equatable, Identifiable, Sendable {
    public let ply: Int
    public let moveNumber: Int
    public let side: Side
    public let playedSAN: String
    public let bestSAN: String?
    public let mark: MoveMark
    public let swingCP: Int
    public let summary: String
    public var id: Int { ply }
}

public struct ReviewSummary: Equatable, Sendable {
    public let whiteCounts: [MoveMark: Int]
    public let blackCounts: [MoveMark: Int]
    public let turningPoints: [ReviewTurningPoint]
}

public struct GameAnalysis: Codable, Sendable, Equatable {
    /// White-positive centipawns for every position, including the start.
    public var scores: [Int]
    /// Marks by move index.
    public var marks: [Int: MoveMark]
    /// Best move UCI by move index (optional for backward compatibility with 1.0–1.3 archives).
    public var bestMoves: [Int: String]?

    public init(scores: [Int] = [], marks: [Int: MoveMark] = [:], bestMoves: [Int: String]? = nil) {
        self.scores = scores
        self.marks = marks
        self.bestMoves = bestMoves
    }

    /// Scores every position and marks moves by how much they gave away or found.
    /// Passes `stop` into each position's search so cancellation halts work promptly.
    public static func run(_ game: Game, ai: ChessAI = ChessAI(tableBits: 16), nodes: Int = 25_000, stop: StopFlag? = nil) -> GameAnalysis? {
        var result = GameAnalysis(scores: [], marks: [:], bestMoves: [:])
        var bests = [Move?]()
        for (index, position) in game.positions.enumerated() {
            if stop?.isRaised == true { return nil }
            let history = game.positions[..<index].map(\.key)
            if let found = ai.analyse(position, history: history, nodes: nodes, stop: stop) {
                if stop?.isRaised == true { return nil }
                result.scores.append(max(-Searcher.mate, min(Searcher.mate, found.score)))
                bests.append(found.move)
                if index < game.moves.count {
                    result.bestMoves?[index] = found.move.uci
                }
            } else {
                if stop?.isRaised == true { return nil }
                result.scores.append(position.isCheck ? (position.sideToMove == .white ? -Searcher.mate : Searcher.mate) : 0)
                bests.append(nil)
            }
        }
        for (index, played) in game.moves.enumerated() {
            if stop?.isRaised == true { return nil }
            let sign = played.piece.side == .white ? 1 : -1
            let before = max(-1500, min(1500, result.scores[index] * sign))
            let after = max(-1500, min(1500, result.scores[index + 1] * sign))
            let loss = before - after
            if loss >= 250 {
                result.marks[index] = .blunder
            } else if loss >= 120 {
                result.marks[index] = .mistake
            } else if bests[index] == played.move, loss < 40, abs(before) < 900 {
                if after > 40, givesUpMaterial(played, in: game.positions[index]) {
                    result.marks[index] = .brilliant
                } else if let second = ai.analyse(game.positions[index], nodes: nodes / 2, excluding: [played.move], stop: stop),
                          before - second.score * sign >= 170, played.captured == nil {
                    result.marks[index] = .best
                }
            }
        }
        return result
    }

    /// Computes per-player mark counts and up to three biggest turning points from real analysis scores.
    public func summary(for game: Game) -> ReviewSummary {
        var white: [MoveMark: Int] = [:]
        var black: [MoveMark: Int] = [:]
        var points: [ReviewTurningPoint] = []
        for (index, played) in game.moves.enumerated() {
            if let mark = marks[index] {
                if played.piece.side == .white { white[mark, default: 0] += 1 } else { black[mark, default: 0] += 1 }
            }
            guard index + 1 < scores.count else { continue }
            let sign = played.piece.side == .white ? 1 : -1
            let before = max(-1500, min(1500, scores[index] * sign))
            let after = max(-1500, min(1500, scores[index + 1] * sign))
            let swing = before - after
            if let mark = marks[index], (mark == .blunder || mark == .mistake || mark == .brilliant) {
                let pos = game.positions[index]
                let bestSAN = bestMoves?[index].flatMap { pos.move(uci: $0) }.map { pos.san($0) }
                let pawns = String(format: "%.1f", Double(abs(swing)) / 100.0)
                let text: String
                if mark == .brilliant {
                    text = "\(played.san) found a sharp tactic."
                } else if let bestSAN, bestSAN != played.san {
                    text = "\(played.san) gave up about \(pawns) pawns; \(bestSAN) was stronger."
                } else {
                    text = "\(played.san) shifted the evaluation by about \(pawns) pawns."
                }
                points.append(ReviewTurningPoint(
                    ply: index + 1,
                    moveNumber: index / 2 + 1,
                    side: played.piece.side,
                    playedSAN: played.san,
                    bestSAN: bestSAN,
                    mark: mark,
                    swingCP: abs(swing),
                    summary: text
                ))
            }
        }
        let topThree = Array(points.sorted { $0.swingCP > $1.swingCP }.prefix(3)).sorted { $0.ply < $1.ply }
        return ReviewSummary(whiteCounts: white, blackCounts: black, turningPoints: topThree)
    }

    /// True when the moved piece can be taken by something cheaper, or by anything when it is unprotected, for less than it won.
    static func givesUpMaterial(_ played: PlayedMove, in position: Position) -> Bool {
        guard played.piece.kind != .pawn, played.piece.kind != .king else { return false }
        let after = position.making(played.move)
        let us = played.piece.side
        var takers = after.attackers(of: played.move.to, by: us.other, occupied: after.occupied)
        let guarded = after.attackers(of: played.move.to, by: us, occupied: after.occupied) != 0
        var cheapest = Int.max
        while takers != 0 {
            let kind = after.piece(at: takers.trailingZeroBitCount)!.kind
            takers &= takers - 1
            if kind == .king, guarded { continue }
            cheapest = min(cheapest, kind == .king ? 0 : kind.points)
        }
        guard cheapest != Int.max else { return false }
        let recovered = (played.captured?.kind.points ?? 0) + (guarded ? cheapest : 0)
        return played.piece.kind.points - recovered >= 2
    }
}
