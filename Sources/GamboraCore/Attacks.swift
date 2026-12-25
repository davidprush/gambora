import Foundation

/// Precomputed attack tables. Sliding pieces use magic bitboards whose multipliers are found once from a fixed seed.
public enum Attacks {
    struct Magic {
        var mask: UInt64
        var magic: UInt64
        var shift: UInt64
        var offset: Int
    }

    struct Slider {
        let magics: UnsafeMutablePointer<Magic>
        let table: UnsafeMutablePointer<UInt64>

        @inline(__always) func attacks(_ square: Int, _ occupied: UInt64) -> UInt64 {
            let m = magics[square]
            return table[m.offset + Int(truncatingIfNeeded: ((occupied & m.mask) &* m.magic) >> m.shift)]
        }
    }

    static let knights: UnsafePointer<UInt64> = leaper([(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)])
    static let kings: UnsafePointer<UInt64> = leaper([(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)])
    static let whitePawns: UnsafePointer<UInt64> = leaper([(1, 1), (-1, 1)])
    static let blackPawns: UnsafePointer<UInt64> = leaper([(1, -1), (-1, -1)])

    static let rookRays = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    static let bishopRays = [(1, 1), (-1, 1), (1, -1), (-1, -1)]
    static let rooks = makeSlider(rookRays, tableSize: 102_400)
    static let bishops = makeSlider(bishopRays, tableSize: 5_248)

    @inline(__always) public static func knight(_ s: Square) -> UInt64 { knights[s] }
    @inline(__always) public static func king(_ s: Square) -> UInt64 { kings[s] }
    @inline(__always) public static func pawn(_ s: Square, by side: Side) -> UInt64 { side == .white ? whitePawns[s] : blackPawns[s] }
    @inline(__always) public static func rook(_ s: Square, _ occupied: UInt64) -> UInt64 { rooks.attacks(s, occupied) }
    @inline(__always) public static func bishop(_ s: Square, _ occupied: UInt64) -> UInt64 { bishops.attacks(s, occupied) }
    @inline(__always) public static func queen(_ s: Square, _ occupied: UInt64) -> UInt64 { rook(s, occupied) | bishop(s, occupied) }

    /// Slow ray walk. Builds the tables and is the reference the tests compare the magics with.
    public static func rayAttacks(_ square: Square, _ occupied: UInt64, diagonal: Bool) -> UInt64 {
        walk(square, occupied, diagonal ? bishopRays : rookRays, trimEdges: false)
    }

    private static func walk(_ square: Int, _ occupied: UInt64, _ rays: [(Int, Int)], trimEdges: Bool) -> UInt64 {
        var result: UInt64 = 0
        for (df, dr) in rays {
            var f = square & 7 + df, r = square >> 3 + dr
            while (0..<8).contains(f), (0..<8).contains(r) {
                if trimEdges, !((0..<8).contains(f + df) && (0..<8).contains(r + dr)) { break }
                let bit = UInt64(1) << UInt64(r * 8 + f)
                result |= bit
                if occupied & bit != 0 { break }
                f += df
                r += dr
            }
        }
        return result
    }

    private static func leaper(_ steps: [(Int, Int)]) -> UnsafePointer<UInt64> {
        let table = UnsafeMutablePointer<UInt64>.allocate(capacity: 64)
        for s in 0..<64 {
            var bits: UInt64 = 0
            for (df, dr) in steps {
                let f = s & 7 + df, r = s >> 3 + dr
                if (0..<8).contains(f), (0..<8).contains(r) { bits |= 1 << UInt64(r * 8 + f) }
            }
            table[s] = bits
        }
        return UnsafePointer(table)
    }

    private static func makeSlider(_ rays: [(Int, Int)], tableSize: Int) -> Slider {
        let magics = UnsafeMutablePointer<Magic>.allocate(capacity: 64)
        let table = UnsafeMutablePointer<UInt64>.allocate(capacity: tableSize)
        table.initialize(repeating: 0, count: tableSize)
        var random = SplitMix64(seed: 0x6A3B_0A2F_19C7_55D1)
        var offset = 0
        var stamp = [Int](repeating: 0, count: 4096)
        var attempt = 0

        for square in 0..<64 {
            let mask = walk(square, 0, rays, trimEdges: true)
            let bits = mask.nonzeroBitCount
            let size = 1 << bits
            let shift = UInt64(64 - bits)
            var subsets = [UInt64](), reference = [UInt64]()
            var subset: UInt64 = 0
            repeat {
                subsets.append(subset)
                reference.append(walk(square, subset, rays, trimEdges: false))
                subset = (subset &- mask) & mask
            } while subset != 0

            while true {
                let candidate = random.next() & random.next() & random.next()
                if ((mask &* candidate) >> 56).nonzeroBitCount < 6 { continue }
                attempt += 1
                var works = true
                for i in 0..<size {
                    let index = Int(truncatingIfNeeded: (subsets[i] &* candidate) >> shift)
                    if stamp[index] != attempt {
                        stamp[index] = attempt
                        table[offset + index] = reference[i]
                    } else if table[offset + index] != reference[i] {
                        works = false
                        break
                    }
                }
                if works {
                    (magics + square).initialize(to: Magic(mask: mask, magic: candidate, shift: shift, offset: offset))
                    break
                }
            }
            offset += size
        }
        return Slider(magics: magics, table: table)
    }
}

/// Small deterministic generator, used for hash keys and magics so every build produces the same values.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Zobrist {
    /// 12 pieces x 64 squares, 16 castling states, 8 en passant files, side to move.
    static let keys: UnsafePointer<UInt64> = {
        let count = 768 + 16 + 8 + 1
        let table = UnsafeMutablePointer<UInt64>.allocate(capacity: count)
        var random = SplitMix64(seed: 0x4741_4D42_4F52_4131)
        for i in 0..<count { table[i] = random.next() }
        return UnsafePointer(table)
    }()

    @inline(__always) static func piece(_ code: UInt8, _ square: Int) -> UInt64 { keys[Int(code) * 64 + square] }
    @inline(__always) static func castling(_ rights: UInt8) -> UInt64 { keys[768 + Int(rights)] }
    @inline(__always) static func enPassant(_ square: Int) -> UInt64 { keys[784 + square & 7] }
    @inline(__always) static var side: UInt64 { keys[792] }
}
