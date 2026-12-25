import Foundation
import GamboraCore
import MLX

/// Which evaluator the Apex tier uses for its policy and value batches.
public enum BackendMode: String, CaseIterable, Codable, Sendable {
    case automatic, mlx, cpuFallback

    /// GAMBORA_EVAL_MODE=cpu forces the deterministic CPU path; =mlx asks for the GPU path.
    public static func resolved(_ requested: BackendMode, environment: [String: String] = ProcessInfo.processInfo.environment) -> BackendMode {
        switch environment["GAMBORA_EVAL_MODE"]?.lowercased() {
        case "cpu": return .cpuFallback
        case "mlx": return .mlx
        default: return requested
        }
    }
}

/// Scores many positions at once. Values are centipawns, white positive.
public protocol PolicyValueBackend: AnyObject, Sendable {
    var name: String { get }
    var usesGPU: Bool { get }
    func values(_ positions: [Position]) throws -> [Float]
}

extension PolicyValueBackend {
    /// Policy over the given moves: softmax of the value head after each move, from the mover's side.
    public func policy(_ position: Position, moves: [Move]) throws -> [Float] {
        guard !moves.isEmpty else { return [] }
        let sign: Float = position.sideToMove == .white ? 1 : -1
        let logits = try values(moves.map { position.making($0) }).map { $0 * sign / 100 }
        let top = logits.max() ?? 0
        let raised = logits.map { exp($0 - top) }
        let total = raised.reduce(0, +)
        return raised.map { $0 / total }
    }
}

/// The network in plain arrays: 768 piece-square inputs, two linear heads (midgame, endgame) and a phase gate.
/// The weights are the published PeSTO values, so they are fixed, tiny (6 KB) and need no download.
enum NetworkLayout {
    static let inputs = 768
    static let heads = 2

    static func weights() -> [Float] { (0..<inputs * heads).map { Float(PestoTables.weights[$0]) } }

    static func encode(_ positions: [Position]) -> (features: [Float], gates: [Float]) {
        var features = [Float](repeating: 0, count: positions.count * inputs)
        var gates = [Float](repeating: 0, count: positions.count * heads)
        for (row, position) in positions.enumerated() {
            var occupied = position.occupied
            while occupied != 0 {
                let square = occupied.trailingZeroBitCount
                occupied &= occupied - 1
                features[row * inputs + Int(position.code(at: square)) * 64 + square] = 1
            }
            let phase = Float(Evaluation.gamePhase(position)) / Float(PestoTables.fullPhase)
            gates[row * heads] = phase
            gates[row * heads + 1] = 1 - phase
        }
        return (features, gates)
    }
}

/// Deterministic Swift evaluator with the same weights as the GPU network.
public final class CPUBackend: PolicyValueBackend {
    public let name = "PeSTO CPU"
    public let usesGPU = false
    public init() {}
    public func values(_ positions: [Position]) -> [Float] { positions.map { Float(Evaluation.pesto($0)) } }
}

/// Runs the network as MLX tensor operations on the Apple Silicon GPU.
public final class MLXBackend: PolicyValueBackend, @unchecked Sendable {
    public enum Failure: Error { case shaderLibraryMissing, selfCheckFailed }

    public let name = "MLX GPU"
    public let usesGPU = true
    private let weights: MLXArray
    private let lock = NSLock()

    /// Fails instead of crashing when the MLX shader library is not next to the app, or when the GPU disagrees with the CPU reference.
    public init() throws {
        guard MLXBackend.shaderLibraryURL() != nil else { throw Failure.shaderLibraryMissing }
        weights = MLXArray(NetworkLayout.weights(), [NetworkLayout.inputs, NetworkLayout.heads])
        let probes = ["rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                      "r1bqk2r/2ppbppp/p1n2n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 w kq - 0 7",
                      "8/5pk1/6p1/3R4/8/6P1/5PK1/3r4 b - - 0 40"].compactMap { Position(fen: $0) }
        let gpu = try values(probes), cpu = CPUBackend().values(probes)
        guard zip(gpu, cpu).allSatisfy({ abs($0 - $1) < 1.5 }) else { throw Failure.selfCheckFailed }
    }

    public func values(_ positions: [Position]) throws -> [Float] {
        guard !positions.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        let (features, gates) = NetworkLayout.encode(positions)
        return try withError {
            let x = MLXArray(features, [positions.count, NetworkLayout.inputs])
            let gate = MLXArray(gates, [positions.count, NetworkLayout.heads])
            let output = (matmul(x, weights) * gate).sum(axis: 1)
            eval(output)
            return output.asArray(Float.self)
        }
    }

    static func shaderLibraryURL() -> URL? {
        let folders = [Bundle.main.executableURL?.deletingLastPathComponent(), Bundle.main.resourceURL].compactMap { $0 }
        for folder in folders {
            for path in ["mlx.metallib", "mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib", "mlx-swift_Cmlx.bundle/default.metallib"] {
                let url = folder.appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}

public enum Backends {
    private static let gpu: MLXBackend? = try? MLXBackend()

    /// The GPU evaluator when it is allowed and passes its self check, otherwise the CPU evaluator.
    public static func make(_ requested: BackendMode) -> any PolicyValueBackend {
        if BackendMode.resolved(requested) == .cpuFallback { return CPUBackend() }
        return gpu ?? CPUBackend()
    }
}
