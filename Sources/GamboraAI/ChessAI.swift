import Foundation
import GamboraCore

public enum AITier: Int, CaseIterable, Codable, Sendable, Identifiable {
    case novice = 1, casual, club, master, apex
    public var id: Int { rawValue }

    public var title: String { ["Novice", "Casual", "Club", "Master", "Apex"][rawValue - 1] }

    public var method: String {
        switch self {
        case .novice: return "Minimax with alpha-beta"
        case .casual: return "Alpha-beta pruning"
        case .club: return "Alpha-beta with move ordering"
        case .master: return "Principal variation and quiescence"
        case .apex: return "Master search with evaluator-ordered moves"
        }
    }

    /// Short label. Apex names the evaluator that really orders its moves on this Mac.
    public func badge(usesGPU: Bool) -> String { ["Depth 2", "Depth 3", "Depth 4", "Iterative PVS", usesGPU ? "MLX GPU" : "CPU Evaluator"][rawValue - 1] }

    /// Design targets, not measured ratings.
    public var targetElo: Int { [600, 1000, 1400, 1900, 2400][rawValue - 1] }
}

public struct AIConfiguration: Sendable, Equatable {
    public var tier: AITier
    /// Seconds per move for the Master and Apex tiers. They search deeper and deeper until this time is up.
    public var thinkingTime: Double
    public var personality: Personality
    public var backend: BackendMode
    /// Changes the small evaluation spread of the first three tiers from game to game.
    public var seed: UInt64
    /// Counts search work instead of time, which makes a move repeatable. Used by tests.
    public var nodeLimit: Int?

    public init(tier: AITier = .club, thinkingTime: Double = 1.5, personality: Personality = .balanced,
                backend: BackendMode = .automatic, seed: UInt64 = 0, nodeLimit: Int? = nil) {
        self.tier = tier
        self.thinkingTime = thinkingTime
        self.personality = personality
        self.backend = backend
        self.seed = seed
        self.nodeLimit = nodeLimit
    }

    public var settings: SearchSettings {
        var s = SearchSettings()
        s.personality = personality
        s.seed = seed
        switch tier {
        case .novice:
            s.depth = 2
            s.iterative = false
            s.principalVariation = false
            s.quiescence = false
            s.ordering = false
            s.transpositions = false
            s.spread = 60
        case .casual:
            s.depth = 3
            s.iterative = false
            s.principalVariation = false
            s.quiescence = false
            s.transpositions = false
            s.spread = 25
        case .club:
            s.depth = 4
            s.principalVariation = false
            s.spread = 6
        case .master, .apex:
            s.depth = 40
            if let nodeLimit { s.nodeLimit = nodeLimit } else { s.timeLimit = thinkingTime }
        }
        return s
    }
}

/// Facade used by the app: choose a move, score a position, or explain a hint.
public final class ChessAI: @unchecked Sendable {
    private let searcher: Searcher
    private let lock = NSLock()

    public init(tableBits: Int = 18) { searcher = Searcher(tableBits: tableBits) }

    public func chooseMove(_ position: Position, history: [UInt64] = [], configuration: AIConfiguration, stop: StopFlag? = nil) -> SearchResult? {
        lock.lock()
        defer { lock.unlock() }
        let started = Date()
        var order = [Move](), settings = configuration.settings
        if configuration.tier == .apex {
            order = ChessAI.policyOrder(position, backend: Backends.make(configuration.backend))
        }
        // A single legal move needs no thought.
        if configuration.tier.rawValue >= AITier.master.rawValue, position.legalMoves().count == 1 { settings.depth = 1 }
        // Ordering the moves is part of the thinking time.
        settings.timeLimit = max(0.01, settings.timeLimit - Date().timeIntervalSince(started))
        return searcher.search(position, history: history, settings: settings, rootOrder: order, stop: stop)
    }

    /// Root moves ranked by the evaluator's score after each of them. Falls back to the CPU evaluator if the GPU call fails.
    static func policyOrder(_ position: Position, backend: any PolicyValueBackend) -> [Move] {
        let moves = position.legalMoves()
        guard let policy = (try? backend.policy(position, moves: moves)) ?? (try? CPUBackend().policy(position, moves: moves)) else { return moves }
        return zip(moves, policy).enumerated().sorted {
            let a = ($0.element.1 * 10_000).rounded(), b = ($1.element.1 * 10_000).rounded()
            return a != b ? a > b : $0.offset < $1.offset
        }.map(\.element.0)
    }

    /// Search score in centipawns, white positive, with the best line.
    public func analyse(_ position: Position, history: [UInt64] = [], nodes: Int = 120_000, excluding: Set<Move> = [], stop: StopFlag? = nil) -> SearchResult? {
        lock.lock()
        defer { lock.unlock() }
        var settings = SearchSettings()
        settings.depth = 30
        settings.nodeLimit = nodes
        guard var result = searcher.search(position, history: history, settings: settings, excluding: excluding, stop: stop) else { return nil }
        if position.sideToMove == .black { result.score = -result.score }
        return result
    }

    public func hint(_ position: Position, history: [UInt64] = [], nodes: Int = 400_000, stop: StopFlag? = nil) -> Hint? {
        guard let result = analyse(position, history: history, nodes: nodes, stop: stop) else { return nil }
        return Hint(position: position, result: result)
    }
}
