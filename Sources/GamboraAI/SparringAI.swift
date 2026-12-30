import CryptoKit
import Foundation
import GamboraCore

/// Sparring stays hidden and off until trained weights pass the quality gate.
public enum SparringFeature {
    public static let isAvailable = false

    public static func isEnabled(_ config: SparringConfig, available: Bool = isAvailable) -> Bool {
        available && config.isEnabled
    }

    /// The configuration the app actually uses. The stored level and pace are preserved.
    public static func effective(_ config: SparringConfig, available: Bool = isAvailable) -> SparringConfig {
        var result = config
        result.isEnabled = isEnabled(config, available: available)
        return result
    }
}

/// Settings for the optional Sparring partner opponent.
public struct SparringConfig: Codable, Equatable, Sendable {
    public static let levels: [Int] = [600, 800, 1000, 1200, 1400, 1600, 1800]

    public var isEnabled: Bool = false
    /// Internal practice level (≈600–≈1800), not an official Elo rating.
    public var level: Int = 1000
    /// Natural thinking pace adds a seeded 0.5–1.5 s presentation delay in untimed games.
    public var naturalPace: Bool = true

    public init(isEnabled: Bool = false, level: Int = 1000, naturalPace: Bool = true) {
        self.isEnabled = isEnabled
        self.level = SparringConfig.clampedLevel(level)
        self.naturalPace = naturalPace
    }

    public static func clampedLevel(_ value: Int) -> Int {
        levels.min(by: { abs($0 - value) < abs($1 - value) }) ?? 1000
    }

    public var closestTier: AITier {
        switch level {
        case ..<800: return .novice
        case 800..<1100: return .casual
        case 1100..<1500: return .club
        case 1500..<1750: return .master
        default: return .apex
        }
    }

    public var label: String { "Sparring · ≈\(level)" }
}

/// Active runtime status of the Sparring opponent.
public enum SparringStatus: Equatable, Sendable {
    case neuralCPU(checksum: String)
    case neuralMLX(checksum: String)
    case pestoFallback(reason: String)

    public var shortLabel: String {
        switch self {
        case .neuralCPU: return "Neural (CPU)"
        case .neuralMLX: return "Neural (MLX)"
        case .pestoFallback: return "CPU Fallback"
        }
    }

    public var detail: String {
        switch self {
        case .neuralCPU(let sum): return "Bundled policy/value network running on deterministic Swift CPU (\(sum.prefix(12)))."
        case .neuralMLX(let sum): return "Bundled policy/value network running on Apple Silicon MLX (\(sum.prefix(12)))."
        case .pestoFallback(let reason): return "Using deterministic PeSTO fallback (\(reason))."
        }
    }
}

/// Fixed binary layout for the compact 832 -> 128 (+16 band) -> 96 -> (value, policy) network.
/// Total parameters: 131,954 (~0.26 MB FP16 / ~0.53 MB FP32, strictly under 4 MB cap).
public struct SparringNetwork: Sendable {
    public static let magic: UInt32 = 0x474D4231 // "GMB1"
    public static let formatVersion: UInt32 = 1
    public static let inputSize = 832
    public static let hidden1 = 128
    public static let bandEmbed = 16
    public static let bandCount = 4
    public static let hidden2 = 96
    public static let moveFeatureSize = 32
    public static let maxBundleBytes = 4 * 1024 * 1024

    public enum LoadError: Error, Equatable {
        case missing
        case oversized
        case badHeader
        case truncated
        case nonFiniteWeights
    }

    public let checksum: String
    private let w1: [Float] // 832 * 128
    private let b1: [Float] // 128
    private let emb: [Float] // 4 * 16
    private let w2: [Float] // (128 + 16) * 96
    private let b2: [Float] // 96
    private let wVal: [Float] // 96
    private let bVal: Float
    private let wPol: [Float] // (96 + 32) -> 1
    private let bPol: Float

    public static var expectedParameterCount: Int {
        inputSize * hidden1 + hidden1 + bandCount * bandEmbed + (hidden1 + bandEmbed) * hidden2 + hidden2 + hidden2 + 1 + (hidden2 + moveFeatureSize) + 1
    }

    public init(data: Data) throws {
        guard data.count <= SparringNetwork.maxBundleBytes else { throw LoadError.oversized }
        guard data.count >= 12 else { throw LoadError.badHeader }
        let magic = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        let ver = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }
        let count = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) })
        guard magic == SparringNetwork.magic, ver == SparringNetwork.formatVersion, count == SparringNetwork.expectedParameterCount else {
            throw LoadError.badHeader
        }
        let expectedBytes = 12 + count * MemoryLayout<Float>.size
        guard data.count == expectedBytes else { throw LoadError.truncated }
        var floats = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                floats[i] = raw.loadUnaligned(fromByteOffset: 12 + i * 4, as: Float.self)
            }
        }
        guard floats.allSatisfy(\.isFinite) else { throw LoadError.nonFiniteWeights }

        let digest = SHA256.hash(data: data)
        checksum = digest.map { String(format: "%02x", $0) }.joined()

        var offset = 0
        func take(_ n: Int) -> [Float] {
            let slice = Array(floats[offset..<(offset + n)])
            offset += n
            return slice
        }
        w1 = take(Self.inputSize * Self.hidden1)
        b1 = take(Self.hidden1)
        emb = take(Self.bandCount * Self.bandEmbed)
        w2 = take((Self.hidden1 + Self.bandEmbed) * Self.hidden2)
        b2 = take(Self.hidden2)
        wVal = take(Self.hidden2)
        bVal = take(1)[0]
        wPol = take(Self.hidden2 + Self.moveFeatureSize)
        bPol = take(1)[0]
    }

    /// Deterministic plain-Swift CPU forward pass. Canonicalizes side-to-move as White.
    public func evaluate(position: Position, moves: [Move], band: Int) -> (value: Float, policy: [Float]) {
        let activeIndices = Self.sparseInputIndices(position)
        var h1 = b1
        for idx in activeIndices {
            let base = idx * Self.hidden1
            for j in 0..<Self.hidden1 { h1[j] += w1[base + j] }
        }
        for j in 0..<Self.hidden1 { if h1[j] < 0 { h1[j] = 0 } }

        let clampedBand = min(max(band, 0), Self.bandCount - 1)
        var h1Cat = h1
        h1Cat.append(contentsOf: emb[(clampedBand * Self.bandEmbed)..<((clampedBand + 1) * Self.bandEmbed)])

        var h2 = b2
        for i in 0..<h1Cat.count {
            let v = h1Cat[i]
            if v == 0 { continue }
            let base = i * Self.hidden2
            for j in 0..<Self.hidden2 { h2[j] += v * w2[base + j] }
        }
        for j in 0..<Self.hidden2 { if h2[j] < 0 { h2[j] = 0 } }

        var rawVal = bVal
        for j in 0..<Self.hidden2 { rawVal += h2[j] * wVal[j] }
        let value = tanh(rawVal)

        var baseLogit = bPol
        for j in 0..<Self.hidden2 { baseLogit += h2[j] * wPol[j] }

        var logits = [Float](repeating: 0, count: moves.count)
        var maxLogit = -Float.greatestFiniteMagnitude
        for (i, move) in moves.enumerated() {
            let mf = Self.moveFeatures(move, in: position)
            var logit = baseLogit
            for k in 0..<Self.moveFeatureSize { logit += mf[k] * wPol[Self.hidden2 + k] }
            logits[i] = logit
            if logit > maxLogit { maxLogit = logit }
        }
        var sumExp: Float = 0
        var probs = [Float](repeating: 0, count: moves.count)
        for i in 0..<moves.count {
            let e = exp(logits[i] - maxLogit)
            probs[i] = e
            sumExp += e
        }
        if sumExp > 0 && sumExp.isFinite {
            for i in 0..<moves.count { probs[i] /= sumExp }
        } else if !moves.isEmpty {
            let uniform = 1.0 / Float(moves.count)
            for i in 0..<moves.count { probs[i] = uniform }
        }
        return (value, probs)
    }

    static func sparseInputIndices(_ position: Position) -> [Int] {
        var indices: [Int] = []
        indices.reserveCapacity(40)
        let flip = position.sideToMove == .black
        for (sq, piece) in position.pieces {
            let canonSq = flip ? (sq ^ 56) : sq
            let isUs = piece.side == position.sideToMove
            let plane = (isUs ? 0 : 6) + piece.kind.rawValue
            indices.append(plane * 64 + canonSq)
        }
        // Context features starting at 768
        let usCastleK = flip ? Position.Castling.blackKing : Position.Castling.whiteKing
        let usCastleQ = flip ? Position.Castling.blackQueen : Position.Castling.whiteQueen
        let themCastleK = flip ? Position.Castling.whiteKing : Position.Castling.blackKing
        let themCastleQ = flip ? Position.Castling.whiteQueen : Position.Castling.blackQueen
        if position.castling & usCastleK != 0 { indices.append(768) }
        if position.castling & usCastleQ != 0 { indices.append(769) }
        if position.castling & themCastleK != 0 { indices.append(770) }
        if position.castling & themCastleQ != 0 { indices.append(771) }
        if position.enPassant >= 0 { indices.append(772 + Squares.file(position.enPassant)) }
        if position.isCheck { indices.append(780) }
        return indices
    }

    static func moveFeatures(_ move: Move, in position: Position) -> [Float] {
        var f = [Float](repeating: 0, count: moveFeatureSize)
        let flip = position.sideToMove == .black
        let from = flip ? (move.from ^ 56) : move.from
        let to = flip ? (move.to ^ 56) : move.to
        f[Squares.file(from)] = 1
        f[8 + Squares.rank(from)] = 1
        f[16 + Squares.file(to)] = 1
        f[24 + Squares.rank(to)] = 1
        if move.isCapture { f[0] += 0.5 }
        if move.promotion != nil { f[1] += 0.5 }
        if move.isCastle { f[2] += 0.5 }
        return f
    }
}

/// Between-game adaptive difficulty recommendation (D5: suggest and ask before applying).
public struct AdaptiveSuggestion: Equatable, Sendable {
    public let currentLevel: Int
    public let suggestedLevel: Int
    public let recentScore: Double
    public let reason: String

    public static func evaluate(currentLevel: Int, recentScores: [Double]) -> AdaptiveSuggestion? {
        guard recentScores.count >= 3 else { return nil }
        let lastThree = Array(recentScores.suffix(3))
        let total = lastThree.reduce(0, +)
        if total >= 2.5, let next = SparringConfig.levels.first(where: { $0 > currentLevel }) {
            return AdaptiveSuggestion(
                currentLevel: currentLevel,
                suggestedLevel: next,
                recentScore: total,
                reason: "You scored \(String(format: "%.1f", total)) / 3 in your last three unassisted games. Ready to try ≈\(next)?"
            )
        }
        if total <= 0.5, let prev = SparringConfig.levels.last(where: { $0 < currentLevel }) {
            return AdaptiveSuggestion(
                currentLevel: currentLevel,
                suggestedLevel: prev,
                recentScore: total,
                reason: "The last three games were tough (\(String(format: "%.1f", total)) / 3). Would you like to practice at ≈\(prev)?"
            )
        }
        return nil
    }
}

/// Sparring partner move chooser with deterministic CPU fallback when neural weights are absent or invalid.
public final class SparringOpponent: @unchecked Sendable {
    private let ai: ChessAI
    public let network: SparringNetwork?
    public let status: SparringStatus

    public init(weightsURL: URL? = nil, tableBits: Int = 16) {
        ai = ChessAI(tableBits: tableBits)
        if let url = weightsURL ?? SparringOpponent.bundledWeightsURL(),
           let data = try? Data(contentsOf: url) {
            do {
                let net = try SparringNetwork(data: data)
                network = net
                status = .neuralCPU(checksum: net.checksum)
            } catch {
                network = nil
                status = .pestoFallback(reason: "weight validation failed")
            }
        } else {
            network = nil
            status = .pestoFallback(reason: "no bundled weights installed")
        }
    }

    public static func bundledWeightsURL() -> URL? {
        let folders = [Bundle.main.resourceURL, Bundle.main.executableURL?.deletingLastPathComponent()].compactMap { $0 }
        for folder in folders {
            let candidate = folder.appendingPathComponent("sparring-v1.gmb")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Deterministic seeded presentation delay (0.5–1.5 s) for untimed Natural pace games.
    public static func thinkingDelay(for config: SparringConfig, legalMoveCount: Int, remainingClock: Double?, seed: UInt64) -> TimeInterval {
        guard config.naturalPace else { return 0 }
        if legalMoveCount <= 1 { return 0.15 }
        if let clock = remainingClock, clock < 60 { return 0.2 }
        var state = seed ^ 0x9E3779B97F4A7C15
        state ^= state >> 30
        state &*= 0xBF58476D1CE4E5B9
        state ^= state >> 27
        let unit = Double(state & 0xFFFF) / 65535.0
        return 0.5 + unit * 1.0
    }

    /// Chooses a legal move conditioned on the Sparring level. Strictly deterministic for a given seed.
    public func chooseMove(
        _ position: Position,
        history: [UInt64] = [],
        config: SparringConfig,
        personality: Personality = .balanced,
        seed: UInt64 = 1,
        stop: StopFlag? = nil
    ) -> SearchResult? {
        let legal = position.legalMoves()
        guard !legal.isEmpty else { return nil }
        if legal.count == 1 {
            return SearchResult(move: legal[0], score: Evaluation.score(position), depth: 1, nodes: 1, line: [legal[0]])
        }

        // If neural network is loaded, blend neural policy with bounded search; otherwise use deterministic PeSTO fallback.
        if let network {
            let band = min(max((config.level - 600) / 350, 0), 3)
            let (_, probs) = network.evaluate(position: position, moves: legal, band: band)
            let chosen = Self.sampleMove(legal: legal, weights: probs, temperature: Self.temperature(for: config.level), seed: seed ^ position.key)
            let score = ai.analyse(position.making(chosen), history: history + [position.key], nodes: 12_000, stop: stop)?.score ?? Evaluation.score(position)
            return SearchResult(move: chosen, score: score, depth: 3, nodes: 12_000, line: [chosen])
        }

        // Deterministic PeSTO fallback scaled to the chosen Sparring level.
        let searchConfig = AIConfiguration(
            tier: config.closestTier,
            thinkingTime: 0.6,
            personality: personality,
            backend: .cpuFallback,
            seed: seed,
            nodeLimit: Self.nodeBudget(for: config.level)
        )
        return ai.chooseMove(position, history: history, configuration: searchConfig, stop: stop)
    }

    private static func nodeBudget(for level: Int) -> Int {
        switch level {
        case ..<800: return 1_500
        case 800..<1000: return 5_000
        case 1000..<1200: return 15_000
        case 1200..<1400: return 40_000
        case 1400..<1600: return 90_000
        case 1600..<1800: return 180_000
        default: return 320_000
        }
    }

    private static func temperature(for level: Int) -> Float {
        switch level {
        case ..<800: return 1.4
        case 800..<1000: return 1.0
        case 1000..<1200: return 0.75
        case 1200..<1400: return 0.5
        case 1400..<1600: return 0.35
        default: return 0.2
        }
    }

    private static func sampleMove(legal: [Move], weights: [Float], temperature: Float, seed: UInt64) -> Move {
        var adjusted = [Double](repeating: 0, count: legal.count)
        var total = 0.0
        let invT = Double(1.0 / max(temperature, 0.05))
        for i in 0..<legal.count {
            let p = max(Double(weights[i]), 1e-6)
            let w = pow(p, invT)
            adjusted[i] = w
            total += w
        }
        var s = seed ^ 0xD1B54A32D192ED03
        s ^= s >> 33
        s &*= 0xFF51AFD7ED558CCD
        s ^= s >> 33
        let r = (Double(s & 0xFFFFFFFF) / Double(UInt32.max)) * total
        var acc = 0.0
        for i in 0..<legal.count {
            acc += adjusted[i]
            if acc >= r { return legal[i] }
        }
        return legal[0]
    }
}
