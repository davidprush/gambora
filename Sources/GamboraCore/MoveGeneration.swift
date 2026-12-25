import Foundation

extension Position {
    /// More than any reachable position can produce.
    public static let moveCapacity = 256

    /// Writes pseudo-legal moves into the buffer and returns how many there are.
    /// With capturesOnly, only captures and promotions are written.
    public func generate(into out: UnsafeMutablePointer<Move>, capturesOnly: Bool = false) -> Int {
        var n = 0
        let us = sideToMove
        let own = sides[us.rawValue], enemy = sides[us.other.rawValue]
        let occ = own | enemy
        let targets = capturesOnly ? enemy : ~own

        @inline(__always) func add(_ from: Int, _ to: Int, _ flag: UInt16) {
            out[n] = Move(from: from, to: to, flag: flag)
            n += 1
        }
        @inline(__always) func addAll(_ from: Int, _ squares: UInt64) {
            var bits = squares
            while bits != 0 {
                let to = bits.trailingZeroBitCount
                bits &= bits - 1
                add(from, to, enemy >> UInt64(to) & 1 != 0 ? Move.Flag.capture : Move.Flag.quiet)
            }
        }
        @inline(__always) func addPawn(_ from: Int, _ to: Int, _ capture: UInt16) {
            if to >= 56 || to < 8 {
                for kind in [UInt16(3), 2, 1, 0] { add(from, to, Move.Flag.promotion | capture | kind) }
            } else {
                add(from, to, capture)
            }
        }

        let forward = us == .white ? 8 : -8
        let homeRank = us == .white ? 1 : 6
        let lastRank = us == .white ? 6 : 1
        var pawns = kinds[0] & own
        while pawns != 0 {
            let from = pawns.trailingZeroBitCount
            pawns &= pawns - 1
            var hits = Attacks.pawn(from, by: us) & enemy
            while hits != 0 {
                addPawn(from, hits.trailingZeroBitCount, Move.Flag.capture)
                hits &= hits - 1
            }
            if enPassant >= 0, Attacks.pawn(from, by: us) >> UInt64(enPassant) & 1 != 0 { add(from, enPassant, Move.Flag.enPassant) }
            let one = from + forward
            if occ >> UInt64(one) & 1 == 0 {
                if !capturesOnly || from >> 3 == lastRank { addPawn(from, one, 0) }
                if !capturesOnly, from >> 3 == homeRank, occ >> UInt64(one + forward) & 1 == 0 {
                    add(from, one + forward, Move.Flag.doublePush)
                }
            }
        }

        var pieces = kinds[1] & own
        while pieces != 0 {
            let from = pieces.trailingZeroBitCount
            pieces &= pieces - 1
            addAll(from, Attacks.knight(from) & targets)
        }
        pieces = (kinds[2] | kinds[4]) & own
        while pieces != 0 {
            let from = pieces.trailingZeroBitCount
            pieces &= pieces - 1
            addAll(from, Attacks.bishop(from, occ) & targets)
        }
        pieces = (kinds[3] | kinds[4]) & own
        while pieces != 0 {
            let from = pieces.trailingZeroBitCount
            pieces &= pieces - 1
            addAll(from, Attacks.rook(from, occ) & targets)
        }

        let king = kingSquare(us)
        addAll(king, Attacks.king(king) & targets)

        if !capturesOnly, castling != 0 {
            let kingRight = us == .white ? Castling.whiteKing : Castling.blackKing
            let queenRight = us == .white ? Castling.whiteQueen : Castling.blackQueen
            let home = us == .white ? 4 : 60
            let them = us.other
            if castling & (kingRight | queenRight) != 0, !isAttacked(home, by: them) {
                if castling & kingRight != 0, occ & (UInt64(0x60) << UInt64(home - 4)) == 0,
                   !isAttacked(home + 1, by: them), !isAttacked(home + 2, by: them) {
                    add(home, home + 2, Move.Flag.castleKing)
                }
                if castling & queenRight != 0, occ & (UInt64(0x0E) << UInt64(home - 4)) == 0,
                   !isAttacked(home - 1, by: them), !isAttacked(home - 2, by: them) {
                    add(home, home - 2, Move.Flag.castleQueen)
                }
            }
        }
        return n
    }

    public func legalMoves() -> [Move] {
        withUnsafeTemporaryAllocation(of: Move.self, capacity: Position.moveCapacity) { buffer in
            let pointer = buffer.baseAddress!
            let count = generate(into: pointer)
            var result = [Move]()
            result.reserveCapacity(count)
            for i in 0..<count where making(pointer[i]).isMoverSafe { result.append(pointer[i]) }
            return result
        }
    }

    public func legalMoves(from square: Square) -> [Move] { legalMoves().filter { $0.from == square } }

    public var hasLegalMove: Bool {
        withUnsafeTemporaryAllocation(of: Move.self, capacity: Position.moveCapacity) { buffer in
            let pointer = buffer.baseAddress!
            let count = generate(into: pointer)
            for i in 0..<count where making(pointer[i]).isMoverSafe { return true }
            return false
        }
    }

    public func move(uci: String) -> Move? { legalMoves().first { $0.uci == uci.lowercased() } }

    /// Counts leaf nodes of the legal move tree, the standard correctness check for move generators.
    public func perft(_ depth: Int) -> Int {
        if depth == 0 { return 1 }
        return withUnsafeTemporaryAllocation(of: Move.self, capacity: Position.moveCapacity) { buffer in
            let pointer = buffer.baseAddress!
            let count = generate(into: pointer)
            var nodes = 0
            for i in 0..<count {
                let next = making(pointer[i])
                if next.isMoverSafe { nodes += next.perft(depth - 1) }
            }
            return nodes
        }
    }

    // MARK: SAN

    public func san(_ move: Move) -> String {
        guard let piece = piece(at: move.from) else { return "--" }
        var text: String
        if move.flag == Move.Flag.castleKing {
            text = "O-O"
        } else if move.flag == Move.Flag.castleQueen {
            text = "O-O-O"
        } else if piece.kind == .pawn {
            text = move.isCapture ? String(Squares.name(move.from).prefix(1)) + "x" : ""
            text += Squares.name(move.to)
            if let promotion = move.promotion { text += "=" + promotion.letter }
        } else {
            let rivals = legalMoves().filter { $0.to == move.to && $0.from != move.from && self.piece(at: $0.from) == piece }
            var hint = ""
            if !rivals.isEmpty {
                let name = Squares.name(move.from)
                if !rivals.contains(where: { Squares.file($0.from) == Squares.file(move.from) }) {
                    hint = String(name.prefix(1))
                } else if !rivals.contains(where: { Squares.rank($0.from) == Squares.rank(move.from) }) {
                    hint = String(name.suffix(1))
                } else {
                    hint = name
                }
            }
            text = piece.kind.letter + hint + (move.isCapture ? "x" : "") + Squares.name(move.to)
        }
        let next = making(move)
        if next.isCheck { text += next.hasLegalMove ? "+" : "#" }
        return text
    }

    /// Reads a SAN move, tolerating missing or extra check marks, annotations and zeros in castling.
    public func move(san raw: String) -> Move? {
        func core(_ text: String) -> String {
            text.replacingOccurrences(of: "0", with: "O").filter { !"+#!?=x".contains($0) }
        }
        let wanted = core(raw)
        guard !wanted.isEmpty else { return nil }
        let legal = legalMoves()
        if let exact = legal.first(where: { core(san($0)) == wanted }) { return exact }
        // Over-specified moves such as Ng1f3 are valid in PGN import.
        let matches = legal.filter { move in
            guard let kind = piece(at: move.from)?.kind, !move.isCastle else { return false }
            let origin = Squares.name(move.from), target = Squares.name(move.to) + (move.promotion?.letter ?? "")
            return [origin, String(origin.prefix(1)), String(origin.suffix(1))].contains { kind.letter + $0 + target == wanted }
        }
        return matches.count == 1 ? matches[0] : nil
    }
}
