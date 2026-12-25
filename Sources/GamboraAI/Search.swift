import Foundation
import GamboraCore
import os

/// A stop request that can be raised from another thread.
public final class StopFlag: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public var isRaised: Bool { state.withLock { $0 } }
    public func raise() { state.withLock { $0 = true } }
}

public struct SearchSettings: Sendable {
    public var depth = 4
    /// Work limit. Counting nodes instead of seconds keeps a result repeatable.
    public var nodeLimit = Int.max
    /// Seconds the search may take. The best move of the deepest finished pass, or of the pass under way, is played.
    public var timeLimit: TimeInterval = .infinity
    public var iterative = true
    public var principalVariation = true
    public var quiescence = true
    public var ordering = true
    public var transpositions = true
    public var personality = Personality.balanced
    /// Evaluation spread in centipawns that makes lower tiers err, and the seed that varies it between games.
    public var spread = 0
    public var seed: UInt64 = 0
    public init() {}
}

public struct SearchResult: Sendable, Equatable {
    public var move: Move
    /// Centipawns from the side to move.
    public var score: Int
    public var depth: Int
    public var nodes: Int
    public var line: [Move]

    /// Moves to mate, positive when the side to move wins.
    public var mateIn: Int? { Searcher.mateDistance(score) }
}

/// Alpha-beta searcher shared by all tiers. One instance is used by one thread at a time.
public final class Searcher: @unchecked Sendable {
    public static let mate = 30_000
    private static let maxPly = 96

    private struct Entry {
        var key: UInt64 = 0
        var move: UInt16 = 0
        var score: Int16 = 0
        var depth: Int8 = -1
        /// 1 exact, 2 lower bound, 3 upper bound.
        var bound: UInt8 = 0
    }

    private let tableMask: Int
    private let table: UnsafeMutablePointer<Entry>
    private let moves: UnsafeMutablePointer<Move>
    private let ranks: UnsafeMutablePointer<Int32>
    private let killers: UnsafeMutablePointer<UInt16>
    private let quietHistory: UnsafeMutablePointer<Int32>
    private let line: UnsafeMutablePointer<Move>
    private let lineLength: UnsafeMutablePointer<Int>
    private let path: UnsafeMutablePointer<UInt64>
    private var pathCount = 0

    private var settings = SearchSettings()
    private var nodes = 0
    private var stopped = false
    private var deadline = Date.distantFuture
    private var stop: StopFlag?

    public init(tableBits: Int = 18) {
        let size = 1 << tableBits
        tableMask = size - 1
        table = .allocate(capacity: size)
        table.initialize(repeating: Entry(), count: size)
        moves = .allocate(capacity: (Searcher.maxPly + 2) * Position.moveCapacity)
        ranks = .allocate(capacity: (Searcher.maxPly + 2) * Position.moveCapacity)
        killers = .allocate(capacity: (Searcher.maxPly + 2) * 2)
        quietHistory = .allocate(capacity: 12 * 64)
        line = .allocate(capacity: (Searcher.maxPly + 2) * (Searcher.maxPly + 2))
        lineLength = .allocate(capacity: Searcher.maxPly + 2)
        path = .allocate(capacity: 4096)
    }

    deinit {
        table.deallocate()
        moves.deallocate()
        ranks.deallocate()
        killers.deallocate()
        quietHistory.deallocate()
        line.deallocate()
        lineLength.deallocate()
        path.deallocate()
    }

    static func mateDistance(_ score: Int) -> Int? {
        let plies = mate - abs(score)
        guard plies <= maxPly else { return nil }
        return score > 0 ? (plies + 1) / 2 : -(plies / 2)
    }

    /// Finds the best move. rootOrder lists moves to try first, best first; excluded moves are skipped at the root.
    public func search(_ position: Position, history: [UInt64] = [], settings: SearchSettings, rootOrder: [Move] = [],
                       excluding: Set<Move> = [], stop: StopFlag? = nil) -> SearchResult? {
        var root = position.legalMoves().filter { !excluding.contains($0) }
        guard !root.isEmpty else { return nil }
        self.settings = settings
        self.stop = stop
        nodes = 0
        stopped = false
        deadline = settings.timeLimit.isFinite ? Date().addingTimeInterval(settings.timeLimit) : .distantFuture
        table.update(repeating: Entry(), count: tableMask + 1)
        killers.initialize(repeating: 0, count: (Searcher.maxPly + 2) * 2)
        quietHistory.initialize(repeating: 0, count: 12 * 64)
        // Only positions since the last irreversible move can repeat.
        let recent = history.suffix(min(position.halfmoveClock, 4000))
        pathCount = 0
        for key in recent {
            path[pathCount] = key
            pathCount += 1
        }
        path[pathCount] = position.key
        pathCount += 1

        if settings.ordering {
            let rank = Dictionary(uniqueKeysWithValues: rootOrder.enumerated().map { ($1, $0) })
            root = root.enumerated().sorted { a, b in
                let ra = rank[a.element] ?? 1000, rb = rank[b.element] ?? 1000
                if ra != rb { return ra < rb }
                let ca = captureRank(position, a.element), cb = captureRank(position, b.element)
                return ca != cb ? ca > cb : a.offset < b.offset
            }.map(\.element)
        }

        var best = SearchResult(move: root[0], score: 0, depth: 0, nodes: 0, line: [root[0]])
        let first = settings.iterative ? 1 : settings.depth
        for depth in first...max(first, min(settings.depth, 64)) {
            var alpha = -Searcher.mate - 1
            var depthBest: SearchResult?
            for (index, move) in root.enumerated() {
                let next = position.making(move)
                path[pathCount] = next.key
                pathCount += 1
                var score: Int
                if index == 0 || !settings.principalVariation {
                    score = -negamax(next, depth - 1, -Searcher.mate - 1, -alpha, 1, true)
                } else {
                    score = -negamax(next, depth - 1, -alpha - 1, -alpha, 1, true)
                    if score > alpha, !stopped { score = -negamax(next, depth - 1, -Searcher.mate - 1, -alpha, 1, true) }
                }
                pathCount -= 1
                if stopped { break }
                if score > alpha {
                    alpha = score
                    let tail = (0..<lineLength[1]).map { line[(Searcher.maxPly + 2) + $0] }
                    depthBest = SearchResult(move: move, score: score, depth: depth, nodes: nodes, line: [move] + tail)
                }
            }
            if let found = depthBest {
                best = found
                if let index = root.firstIndex(of: found.move), settings.ordering {
                    root.remove(at: index)
                    root.insert(found.move, at: 0)
                }
            }
            if stopped || abs(best.score) > Searcher.mate - depth { break }
        }
        best.nodes = nodes
        return best
    }

    @inline(__always) private func captureRank(_ p: Position, _ move: Move) -> Int32 {
        var rank: Int32 = 0
        if move.isCapture {
            let victim = move.isEnPassant ? 0 : Int32(p.code(at: move.to) % 6)
            rank = 1_000_000 + victim * 100 - Int32(p.code(at: move.from) % 6)
        }
        if move.isPromotion { rank += 900_000 + Int32(move.flag & 3) * 1000 }
        return rank
    }

    private func staticScore(_ p: Position) -> Int {
        var score = Evaluation.score(p, personality: settings.personality)
        if settings.spread > 0 {
            var mix = SplitMix64(seed: p.key ^ settings.seed &* 0x9E37_79B9)
            score += Int(mix.next() % UInt64(settings.spread * 2 + 1)) - settings.spread
        }
        return p.sideToMove == .white ? score : -score
    }

    @inline(__always) private func countNode() {
        nodes += 1
        if nodes >= settings.nodeLimit {
            stopped = true
        } else if nodes & 2047 == 0, stop?.isRaised == true || Date() > deadline {
            stopped = true
        }
    }

    @inline(__always) private func pickNext(_ base: Int, _ index: Int, _ count: Int) -> Move {
        var top = index
        var i = index + 1
        while i < count {
            if ranks[base + i] > ranks[base + top] { top = i }
            i += 1
        }
        if top != index {
            swap(&moves[base + top], &moves[base + index])
            swap(&ranks[base + top], &ranks[base + index])
        }
        return moves[base + index]
    }

    private func negamax(_ p: Position, _ depthIn: Int, _ alphaIn: Int, _ beta: Int, _ ply: Int, _ allowNull: Bool) -> Int {
        lineLength[ply] = 0
        if p.halfmoveClock >= 100 || p.hasInsufficientMaterial { return p.halfmoveClock >= 100 && p.isCheck && !p.hasLegalMove ? -Searcher.mate + ply : 0 }
        if p.halfmoveClock >= 4 {
            var back = pathCount - 3
            let oldest = max(0, pathCount - 1 - p.halfmoveClock)
            while back >= oldest {
                if path[back] == p.key { return 0 }
                back -= 2
            }
        }

        let inCheck = p.isCheck
        var depth = depthIn
        if inCheck, settings.principalVariation, ply < 40 { depth += 1 }
        if depth <= 0 {
            if settings.quiescence { return quiesce(p, alphaIn, beta, ply) }
            countNode()
            if inCheck, !p.hasLegalMove { return -Searcher.mate + ply }
            if !inCheck, !p.hasLegalMove { return 0 }
            return staticScore(p)
        }
        if ply >= Searcher.maxPly { return staticScore(p) }
        countNode()
        if stopped { return 0 }

        var alpha = alphaIn
        let slot = Int(truncatingIfNeeded: p.key) & tableMask
        var hashMove: UInt16 = 0
        if settings.transpositions {
            let entry = table[slot]
            if entry.key == p.key, entry.bound != 0 {
                hashMove = entry.move
                if Int(entry.depth) >= depth, beta - alphaIn == 1 {
                    var score = Int(entry.score)
                    if score > Searcher.mate - 200 { score -= ply } else if score < -Searcher.mate + 200 { score += ply }
                    if entry.bound == 1 || (entry.bound == 2 && score >= beta) || (entry.bound == 3 && score <= alphaIn) { return score }
                }
            }
        }

        // Null move: if passing still beats beta, a real move will too. Skipped in pawn endings, where zugzwang is common.
        if settings.principalVariation, allowNull, !inCheck, depth >= 3, beta - alphaIn == 1, abs(beta) < Searcher.mate - 200 {
            let own = p.bitboard(p.sideToMove)
            let light = p.bitboard(p.sideToMove, .pawn) | p.bitboard(p.sideToMove, .king)
            if own & ~light != 0, staticScore(p) >= beta {
                let next = p.passing()
                path[pathCount] = next.key
                pathCount += 1
                let score = -negamax(next, depth - 3, -beta, -beta + 1, ply + 1, false)
                pathCount -= 1
                if stopped { return 0 }
                if score >= beta { return abs(score) > Searcher.mate - 200 ? beta : score }
            }
        }

        let base = ply * Position.moveCapacity
        let count = p.generate(into: moves + base)
        if settings.ordering {
            for i in 0..<count {
                let move = moves[base + i]
                if move.raw == hashMove, hashMove != 0 {
                    ranks[base + i] = 10_000_000
                } else if move.isCapture || move.isPromotion {
                    ranks[base + i] = captureRank(p, move)
                } else if move.raw == killers[ply * 2] {
                    ranks[base + i] = 900_000
                } else if move.raw == killers[ply * 2 + 1] {
                    ranks[base + i] = 800_000
                } else {
                    ranks[base + i] = min(700_000, quietHistory[Int(p.code(at: move.from)) * 64 + move.to])
                }
            }
        }

        var best = -Searcher.mate - 1
        var bestMove = Move.none
        var played = 0
        for i in 0..<count {
            let move = settings.ordering ? pickNext(base, i, count) : moves[base + i]
            let next = p.making(move)
            if !next.isMoverSafe { continue }
            played += 1
            path[pathCount] = next.key
            pathCount += 1
            var score: Int
            if played == 1 || !settings.principalVariation {
                score = -negamax(next, depth - 1, -beta, -alpha, ply + 1, true)
            } else {
                // Late quiet moves are tried one ply shallower first.
                let reduce = depth >= 3 && played > 4 && !move.isCapture && !move.isPromotion && !inCheck ? (played > 14 ? 2 : 1) : 0
                score = -negamax(next, depth - 1 - reduce, -alpha - 1, -alpha, ply + 1, true)
                if score > alpha, reduce > 0, !stopped { score = -negamax(next, depth - 1, -alpha - 1, -alpha, ply + 1, true) }
                if score > alpha, score < beta, !stopped { score = -negamax(next, depth - 1, -beta, -alpha, ply + 1, true) }
            }
            pathCount -= 1
            if stopped { return 0 }
            if score > best {
                best = score
                bestMove = move
                if score > alpha {
                    alpha = score
                    let width = Searcher.maxPly + 2
                    line[ply * width] = move
                    let tail = min(lineLength[ply + 1], width - 1)
                    for k in 0..<tail { line[ply * width + 1 + k] = line[(ply + 1) * width + k] }
                    lineLength[ply] = tail + 1
                }
                if alpha >= beta {
                    if !move.isCapture, !move.isPromotion {
                        if killers[ply * 2] != move.raw {
                            killers[ply * 2 + 1] = killers[ply * 2]
                            killers[ply * 2] = move.raw
                        }
                        quietHistory[Int(p.code(at: move.from)) * 64 + move.to] += Int32(depth * depth)
                    }
                    break
                }
            }
        }
        if played == 0 { return inCheck ? -Searcher.mate + ply : 0 }

        if settings.transpositions {
            var stored = best
            if stored > Searcher.mate - 200 { stored += ply } else if stored < -Searcher.mate + 200 { stored -= ply }
            table[slot] = Entry(key: p.key, move: bestMove.raw, score: Int16(clamping: stored), depth: Int8(clamping: depth),
                                bound: best >= beta ? 2 : (best > alphaIn ? 1 : 3))
        }
        return best
    }

    /// Follows captures and promotions until the position is quiet, so exchanges are never scored halfway.
    private func quiesce(_ p: Position, _ alphaIn: Int, _ beta: Int, _ ply: Int) -> Int {
        countNode()
        if stopped { return 0 }
        lineLength[ply] = 0
        let inCheck = p.isCheck
        var best = -Searcher.mate + ply
        var alpha = alphaIn
        if !inCheck || ply >= Searcher.maxPly {
            best = staticScore(p)
            if best >= beta || ply >= Searcher.maxPly { return best }
            alpha = max(alpha, best)
        }
        let base = ply * Position.moveCapacity
        let count = p.generate(into: moves + base, capturesOnly: !inCheck)
        for i in 0..<count { ranks[base + i] = captureRank(p, moves[base + i]) }
        let standing = best
        for i in 0..<count {
            let move = pickNext(base, i, count)
            if !inCheck, !move.isPromotion {
                let victim = move.isEnPassant ? 0 : Int(p.code(at: move.to) % 6)
                if standing + PestoTables.midgameValue[victim] + 200 < alpha { continue }
            }
            let next = p.making(move)
            if !next.isMoverSafe { continue }
            let score = -quiesce(next, -beta, -alpha, ply + 1)
            if stopped { return 0 }
            if score > best {
                best = score
                alpha = max(alpha, score)
                if alpha >= beta { break }
            }
        }
        return best
    }
}
