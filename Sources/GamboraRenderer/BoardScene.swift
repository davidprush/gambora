import Foundation
import GamboraCore
import simd

/// One piece to draw. Position is in world units with the board centred on the origin and its top at y = 0.
public struct PieceInstance: Equatable, Sendable {
    public var piece: Piece
    public var position: SIMD3<Float>
    public var scale: Float = 1
    public var alpha: Float = 1
    /// Lean in radians and the horizontal direction it leans to.
    public var lean: Float = 0
    public var leanDirection = SIMD2<Float>(0, 0)
}

public struct BoardMark: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let selected = BoardMark(rawValue: 1)
    public static let move = BoardMark(rawValue: 2)
    public static let capture = BoardMark(rawValue: 4)
    public static let lastMove = BoardMark(rawValue: 8)
    public static let check = BoardMark(rawValue: 16)
    public static let hint = BoardMark(rawValue: 32)
    public static let pointer = BoardMark(rawValue: 64)
    /// Keyboard cursor.
    public static let cursor = BoardMark(rawValue: 128)
    public static let coachSuggested = BoardMark(rawValue: 512)
    public static let coachRisky = BoardMark(rawValue: 1024)
}

public struct HintArc: Equatable, Sendable {
    public var from: Square
    public var to: Square
    public init(from: Square, to: Square) {
        self.from = from
        self.to = to
    }
}

/// A picture of the board at one instant. It is a pure function of position, move and progress, so playback,
/// scrubbing and tests all draw exactly the same frames.
public struct BoardScene: Equatable, Sendable {
    public var pieces: [PieceInstance] = []
    public var marks: [Square: BoardMark] = [:]
    public var arc: HintArc?

    public init() {}

    public init(_ position: Position) { pieces = BoardScene.standing(position) }

    static func standing(_ position: Position) -> [PieceInstance] {
        position.pieces.map { PieceInstance(piece: $0.piece, position: BoardGeometry.centre($0.square)) }
    }

    /// Seconds the animation of a move takes.
    public static func duration(_ move: Move, piece: PieceKind) -> Double {
        let distance = Double(simd_distance(BoardGeometry.centre(move.from), BoardGeometry.centre(move.to)))
        return (piece == .knight ? 0.62 : 0.40) + min(distance, 7) * 0.045
    }

    /// The board while a move is under way. Progress runs from 0 to 1.
    public init(before: Position, move: Move, progress: Double) {
        guard let mover = before.piece(at: move.from), progress > 0 else {
            self.init(before)
            return
        }
        if progress >= 1 {
            self.init(before.making(move))
            return
        }
        self.init()
        let t = Float(progress)
        let from = BoardGeometry.centre(move.from), to = BoardGeometry.centre(move.to)
        let direction = simd_length(to - from) > 0 ? simd_normalize(SIMD2(to.x - from.x, to.z - from.z)) : SIMD2(0, 0)
        let victim: Square? = move.isEnPassant ? (mover.side == .white ? move.to - 8 : move.to + 8) : (move.isCapture ? move.to : nil)
        let rook: (from: Square, to: Square)? = move.isCastle ? (move.to > move.from ? (move.from + 3, move.from + 1) : (move.from - 4, move.from - 1)) : nil

        for item in BoardScene.standing(before) {
            let square = BoardGeometry.square(at: SIMD2(item.position.x, item.position.z))
            var piece = item
            if square == move.from {
                let travel = smoothstep(0, 1, t)
                piece.position = from + (to - from) * travel
                if mover.kind == .knight {
                    // The knight leaps over whatever stands between.
                    piece.position.y = 4 * 1.45 * travel * (1 - travel)
                    piece.lean = sin(travel * .pi * 2) * 0.16
                    piece.leanDirection = direction
                } else {
                    let lift: Float = move.isCapture ? 0.26 : 0.10
                    piece.position.y = lift * sin(travel * .pi)
                }
                if move.isPromotion, t > 0.72 { piece.scale = max(0.02, 1 - smoothstep(0.72, 0.86, t)) }
            } else if square == victim {
                // The captured piece tips away from the attacker, sinks and fades.
                let start: Float = mover.kind == .knight ? 0.62 : 0.42
                let fall = smoothstep(start, 1, t)
                piece.lean = fall * 1.25
                piece.leanDirection = direction
                piece.position += SIMD3(direction.x, 0, direction.y) * fall * 0.42
                piece.position.y = -fall * fall * 0.10
                piece.alpha = 1 - smoothstep(0.45, 1, fall)
                piece.scale = 1 - fall * 0.18
            } else if let rook, square == rook.from {
                let travel = smoothstep(0.18, 1, t)
                let end = BoardGeometry.centre(rook.to)
                piece.position = piece.position + (end - piece.position) * travel
                piece.position.y = 4 * 1.95 * travel * (1 - travel)
            }
            if piece.alpha > 0.01 { pieces.append(piece) }
        }
        if let kind = move.promotion, t > 0.80 {
            let grow = smoothstep(0.80, 1, t)
            pieces.append(PieceInstance(piece: Piece(mover.side, kind), position: to + SIMD3(0, (1 - grow) * 0.35, 0), scale: max(0.05, grow)))
        }
    }

    public mutating func mark(_ square: Square, _ mark: BoardMark) { marks[square, default: []].insert(mark) }
}

public enum BoardGeometry {
    /// Half the outer width of the board with its frame.
    public static let half: Float = 4.72
    static let thickness: Float = 0.44

    /// White sits towards +z and the a-file is at -x.
    public static func centre(_ square: Square) -> SIMD3<Float> {
        SIMD3(Float(Squares.file(square)) - 3.5, 0, 3.5 - Float(Squares.rank(square)))
    }

    public static func square(at p: SIMD2<Float>) -> Square? {
        let file = Int((p.x + 4).rounded(.down)), row = Int((p.y + 4).rounded(.down))
        guard (0..<8).contains(file), (0..<8).contains(row) else { return nil }
        return Squares.at(file: file, rank: 7 - row)
    }

    /// Points along the hint arc. It clears every piece on the way.
    static func arcPoint(_ arc: HintArc, _ t: Float) -> SIMD3<Float> {
        let a = centre(arc.from), b = centre(arc.to)
        let peak: Float = 1.75 + simd_distance(a, b) * 0.10
        var p = a + (b - a) * t
        p.y = 0.10 + 4 * peak * t * (1 - t)
        return p
    }

    /// Where a label for the arc belongs.
    public static func arcTop(_ arc: HintArc) -> SIMD3<Float> { arcPoint(arc, 0.5) + SIMD3(0, 0.24, 0) }

    public static func pieceTop(_ kind: PieceKind, on square: Square) -> SIMD3<Float> { centre(square) + SIMD3(0, PieceMeshes.size(kind).height + 0.15, 0) }
}
