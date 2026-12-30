import Foundation

/// Starting material handicap for local games (Pass & Play or against the computer).
public enum OddsKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case equal
    case pawnF
    case knightQ
    case rookQ

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .equal: return "Equal game"
        case .pawnF: return "Pawn odds"
        case .knightQ: return "Knight odds"
        case .rookQ: return "Rook odds"
        }
    }

    public func summary(giver: Side) -> String {
        let sideName = giver == .white ? "White" : "Black"
        switch self {
        case .equal: return "Both sides start with all pieces."
        case .pawnF: return "\(sideName) starts without the \(giver == .white ? "f2" : "f7") pawn."
        case .knightQ: return "\(sideName) starts without the \(giver == .white ? "b1" : "b8") knight."
        case .rookQ: return "\(sideName) starts without the \(giver == .white ? "a1" : "a8") rook."
        }
    }

    public var removedKind: PieceKind? {
        switch self {
        case .equal: return nil
        case .pawnF: return .pawn
        case .knightQ: return .knight
        case .rookQ: return .rook
        }
    }

    public func removedSquare(for giver: Side) -> Square? {
        switch self {
        case .equal: return nil
        case .pawnF: return Squares.parse(giver == .white ? "f2" : "f7")
        case .knightQ: return Squares.parse(giver == .white ? "b1" : "b8")
        case .rookQ: return Squares.parse(giver == .white ? "a1" : "a8")
        }
    }
}

/// Complete handicap configuration, stored separately so removed pieces are never shown as captures.
public struct OddsConfig: Codable, Equatable, Hashable, Sendable {
    public var kind: OddsKind
    public var giver: Side

    public init(kind: OddsKind = .equal, giver: Side = .black) {
        self.kind = kind
        self.giver = giver
    }

    public static let equal = OddsConfig(kind: .equal, giver: .black)

    public var isHandicap: Bool { kind != .equal }

    public var removedPiece: Piece? {
        kind.removedKind.map { Piece(giver, $0) }
    }

    /// Material points given as initial odds (positive for the receiver).
    public var materialPoints: Int { kind.removedKind?.points ?? 0 }

    public var badgeText: String? {
        guard isHandicap, let sq = kind.removedSquare(for: giver) else { return nil }
        let side = giver == .white ? "White" : "Black"
        return "\(side) gives \(Squares.name(sq)) \(kind.removedKind!.name.lowercased()) odds"
    }

    /// Generates a validated starting position. Removing a rook also clears its queenside castling right.
    public func startingPosition() -> Position {
        guard let sq = kind.removedSquare(for: giver) else { return .start }
        var pos = Position.start
        let code = pos.code(at: sq)
        if code != Position.empty {
            pos.remove(code, sq)
        }
        if kind == .rookQ {
            let mask: UInt8 = giver == .white ? ~Position.Castling.whiteQueen : ~Position.Castling.blackQueen
            let nextCastling = pos.castling & mask
            if nextCastling != pos.castling {
                pos.castling = nextCastling
            }
        }
        // Rebuild cleanly via FEN so Zobrist key and validation are guaranteed exact.
        return Position(fen: pos.fen) ?? .start
    }
}
