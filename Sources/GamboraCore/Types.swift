import Foundation

public enum Side: Int, Sendable, Codable, CaseIterable, Hashable {
    case white, black
    public var other: Side { self == .white ? .black : .white }
    public var name: String { self == .white ? "White" : "Black" }
}

public enum PieceKind: Int, Sendable, Codable, CaseIterable, Hashable {
    case pawn, knight, bishop, rook, queen, king

    public var name: String {
        switch self {
        case .pawn: return "Pawn"
        case .knight: return "Knight"
        case .bishop: return "Bishop"
        case .rook: return "Rook"
        case .queen: return "Queen"
        case .king: return "King"
        }
    }

    /// SAN letter. Pawns have none.
    public var letter: String { ["", "N", "B", "R", "Q", "K"][rawValue] }
    /// Conventional pawn units, used by the captured-material display.
    public var points: Int { [1, 3, 3, 5, 9, 0][rawValue] }
}

public struct Piece: Hashable, Sendable, Codable {
    public var side: Side
    public var kind: PieceKind

    public init(_ side: Side, _ kind: PieceKind) {
        self.side = side
        self.kind = kind
    }

    /// 0...5 for white, 6...11 for black.
    public var code: UInt8 { UInt8(side.rawValue * 6 + kind.rawValue) }

    public init?(code: UInt8) {
        guard code < 12 else { return nil }
        self.init(code < 6 ? .white : .black, PieceKind(rawValue: Int(code % 6))!)
    }

    public var fenCharacter: Character {
        let c = ["p", "n", "b", "r", "q", "k"][kind.rawValue]
        return Character(side == .white ? c.uppercased() : c)
    }

    public init?(fen character: Character) {
        guard let index = Array("pnbrqk").firstIndex(of: Character(character.lowercased())) else { return nil }
        self.init(character.isUppercase ? .white : .black, PieceKind(rawValue: index)!)
    }
}

/// Square index, a1 = 0, h1 = 7, h8 = 63.
public typealias Square = Int

public enum Squares {
    public static func file(_ square: Square) -> Int { square & 7 }
    public static func rank(_ square: Square) -> Int { square >> 3 }
    public static func at(file: Int, rank: Int) -> Square { rank * 8 + file }

    public static func name(_ square: Square) -> String {
        let files = ["a", "b", "c", "d", "e", "f", "g", "h"]
        return files[file(square)] + String(rank(square) + 1)
    }

    public static func parse(_ text: String) -> Square? {
        let bytes = Array(text.utf8)
        guard bytes.count == 2, (97...104).contains(bytes[0]), (49...56).contains(bytes[1]) else { return nil }
        return at(file: Int(bytes[0]) - 97, rank: Int(bytes[1]) - 49)
    }

    /// True for the light-coloured squares.
    public static func isLight(_ square: Square) -> Bool { (file(square) + rank(square)) % 2 == 1 }
}

/// A move packed into 16 bits: origin, destination and a 4-bit flag.
public struct Move: Hashable, Sendable {
    public enum Flag {
        public static let quiet: UInt16 = 0
        public static let doublePush: UInt16 = 1
        public static let castleKing: UInt16 = 2
        public static let castleQueen: UInt16 = 3
        public static let capture: UInt16 = 4
        public static let enPassant: UInt16 = 5
        /// 8...11 promote to N, B, R, Q; add 4 for a capture.
        public static let promotion: UInt16 = 8
    }

    public let raw: UInt16

    @inline(__always) public init(raw: UInt16) { self.raw = raw }

    @inline(__always) public init(from: Square, to: Square, flag: UInt16 = Flag.quiet) {
        raw = UInt16(truncatingIfNeeded: from) | UInt16(truncatingIfNeeded: to) << 6 | flag << 12
    }

    public static let none = Move(raw: 0)

    @inline(__always) public var from: Square { Int(raw & 63) }
    @inline(__always) public var to: Square { Int((raw >> 6) & 63) }
    @inline(__always) public var flag: UInt16 { raw >> 12 }
    @inline(__always) public var isPromotion: Bool { flag & 8 != 0 }
    @inline(__always) public var isCapture: Bool { flag & 4 != 0 }
    @inline(__always) public var isEnPassant: Bool { flag == Flag.enPassant }
    @inline(__always) public var isCastle: Bool { flag == Flag.castleKing || flag == Flag.castleQueen }

    public var promotion: PieceKind? { isPromotion ? PieceKind(rawValue: Int(flag & 3) + 1) : nil }

    /// Long algebraic form used by the LAN protocol and the archive, such as e2e4 or e7e8q.
    public var uci: String {
        Squares.name(from) + Squares.name(to) + (promotion?.letter.lowercased() ?? "")
    }
}
