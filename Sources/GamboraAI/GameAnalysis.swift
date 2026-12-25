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

public struct GameAnalysis: Codable, Sendable, Equatable {
    /// White-positive centipawns for every position, including the start.
    public var scores: [Int]
    /// Marks by move index.
    public var marks: [Int: MoveMark]

    public init(scores: [Int] = [], marks: [Int: MoveMark] = [:]) {
        self.scores = scores
        self.marks = marks
    }

    /// Scores every position and marks moves by how much they gave away or found.
    public static func run(_ game: Game, ai: ChessAI = ChessAI(tableBits: 16), nodes: Int = 25_000, stop: StopFlag? = nil) -> GameAnalysis? {
        var result = GameAnalysis()
        var bests = [Move?]()
        for (index, position) in game.positions.enumerated() {
            if stop?.isRaised == true { return nil }
            let history = game.positions[..<index].map(\.key)
            if let found = ai.analyse(position, history: history, nodes: nodes) {
                result.scores.append(max(-Searcher.mate, min(Searcher.mate, found.score)))
                bests.append(found.move)
            } else {
                result.scores.append(position.isCheck ? (position.sideToMove == .white ? -Searcher.mate : Searcher.mate) : 0)
                bests.append(nil)
            }
        }
        for (index, played) in game.moves.enumerated() {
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
                } else if let second = ai.analyse(game.positions[index], nodes: nodes / 2, excluding: [played.move]),
                          before - second.score * sign >= 170, played.captured == nil {
                    result.marks[index] = .best
                }
            }
        }
        return result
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
