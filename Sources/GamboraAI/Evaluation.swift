import Foundation
import GamboraCore

/// Playing style. It scales the positional terms on top of the shared piece-square evaluation.
public enum Personality: String, CaseIterable, Codable, Sendable, Identifiable {
    case balanced, aggressive, solid, positional
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    public var detail: String {
        switch self {
        case .balanced: return "Even weight on attack, structure and activity"
        case .aggressive: return "Values king attacks and open lines"
        case .solid: return "Values king safety and sound pawns"
        case .positional: return "Values activity and pawn structure"
        }
    }

    /// Percent weights: mobility, king attack, pawn structure, king shelter.
    var weights: (mobility: Int, attack: Int, structure: Int, shelter: Int) {
        switch self {
        case .balanced: return (100, 100, 100, 100)
        case .aggressive: return (130, 240, 60, 70)
        case .solid: return (80, 60, 150, 190)
        case .positional: return (165, 80, 175, 110)
        }
    }
}

public enum Evaluation {
    /// PeSTO tapered score in centipawns, white positive.
    public static func pesto(_ position: Position) -> Int {
        var mg = 0, eg = 0, phase = 0
        let weights = PestoTables.weights
        var occupied = position.occupied
        while occupied != 0 {
            let square = occupied.trailingZeroBitCount
            occupied &= occupied - 1
            let code = Int(position.code(at: square))
            let row = (code * 64 + square) * 2
            mg += Int(weights[row])
            eg += Int(weights[row + 1])
            phase += PestoTables.phaseWeight[code % 6]
        }
        phase = min(phase, PestoTables.fullPhase)
        return (mg * phase + eg * (PestoTables.fullPhase - phase)) / PestoTables.fullPhase
    }

    static func gamePhase(_ position: Position) -> Int {
        var phase = 0
        for kind in [PieceKind.knight, .bishop, .rook, .queen] {
            phase += (position.bitboard(.white, kind) | position.bitboard(.black, kind)).nonzeroBitCount * PestoTables.phaseWeight[kind.rawValue]
        }
        return min(phase, PestoTables.fullPhase)
    }

    /// Full static score, white positive.
    public static func score(_ position: Position, personality: Personality = .balanced) -> Int {
        let phase = gamePhase(position)
        return pesto(position)
            + side(position, .white, personality, phase)
            - side(position, .black, personality, phase)
    }

    private static let fileMask: UInt64 = 0x0101_0101_0101_0101

    private static func side(_ p: Position, _ us: Side, _ personality: Personality, _ phase: Int) -> Int {
        let w = personality.weights
        let them = us.other
        let own = p.bitboard(us), occ = p.occupied
        let pawns = p.bitboard(us, .pawn), enemyPawns = p.bitboard(them, .pawn)
        let zone = Attacks.king(p.kingSquare(them)) | (1 << UInt64(p.kingSquare(them)))
        var mobility = 0, attackUnits = 0, structure = 0, shelter = 0

        func activity(_ kind: PieceKind, base: Int, step: Int, unit: Int, _ attacks: (Int) -> UInt64) {
            var bits = p.bitboard(us, kind)
            while bits != 0 {
                let square = bits.trailingZeroBitCount
                bits &= bits - 1
                let reach = attacks(square)
                mobility += ((reach & ~own).nonzeroBitCount - base) * step
                attackUnits += (reach & zone).nonzeroBitCount * unit
            }
        }
        activity(.knight, base: 4, step: 3, unit: 3) { Attacks.knight($0) }
        activity(.bishop, base: 6, step: 3, unit: 3) { Attacks.bishop($0, occ) }
        activity(.rook, base: 7, step: 2, unit: 4) { Attacks.rook($0, occ) }
        activity(.queen, base: 13, step: 1, unit: 6) { Attacks.queen($0, occ) }

        var bits = pawns
        while bits != 0 {
            let square = bits.trailingZeroBitCount
            bits &= bits - 1
            let file = square & 7, rank = square >> 3
            let column = fileMask << UInt64(file)
            let left = file > 0 ? fileMask << UInt64(file - 1) : 0
            let right = file < 7 ? fileMask << UInt64(file + 1) : 0
            if (pawns & column).nonzeroBitCount > 1 { structure -= 8 }
            if pawns & (left | right) == 0 { structure -= 12 }
            let ahead: UInt64 = us == .white
                ? (rank == 7 ? 0 : ~UInt64(0) << UInt64((rank + 1) * 8))
                : (rank == 0 ? 0 : ~UInt64(0) >> UInt64((8 - rank) * 8))
            if enemyPawns & (column | left | right) & ahead == 0 {
                let steps = us == .white ? rank : 7 - rank
                structure += [0, 4, 8, 16, 30, 52, 85, 0][steps]
            }
        }

        let king = p.kingSquare(us)
        let front = us == .white ? Attacks.king(king) << 8 | Attacks.king(king) : Attacks.king(king) >> 8 | Attacks.king(king)
        shelter += min(3, (front & pawns).nonzeroBitCount) * 9
        if (fileMask << UInt64(king & 7)) & pawns == 0 { shelter -= 14 }

        var total = p.bitboard(us, .bishop).nonzeroBitCount >= 2 ? 28 : 0
        total += mobility * w.mobility / 100
        total += min(attackUnits * attackUnits / 6, 160) * w.attack / 100 * phase / 24
        total += structure * w.structure / 100
        total += shelter * w.shelter / 100 * phase / 24
        return total
    }
}
