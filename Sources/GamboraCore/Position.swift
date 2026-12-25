import Foundation

/// A full chess position. A plain value, so copying it is how a move is made and unmade.
public struct Position: Hashable, Sendable {
    public enum Castling {
        public static let whiteKing: UInt8 = 1
        public static let whiteQueen: UInt8 = 2
        public static let blackKing: UInt8 = 4
        public static let blackQueen: UInt8 = 8
    }

    public static let empty: UInt8 = 255

    /// One bitboard per piece kind, both sides together.
    var kinds = SIMD8<UInt64>(repeating: 0)
    var sides = SIMD2<UInt64>(repeating: 0)
    /// Mailbox copy of the board: piece code per square, 255 when empty.
    var board = SIMD64<UInt8>(repeating: Position.empty)

    public internal(set) var sideToMove: Side = .white
    public internal(set) var castling: UInt8 = 0
    /// Set only when a legal en passant capture exists, so repetition follows the FIDE definition.
    public internal(set) var enPassant: Square = -1
    public internal(set) var halfmoveClock = 0
    public internal(set) var fullmoveNumber = 1
    /// Zobrist hash of placement, side to move, castling rights and en passant.
    public internal(set) var key: UInt64 = 0

    init() {}

    public static let start = Position(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")!

    // MARK: Reading

    @inline(__always) public func bitboard(_ side: Side, _ kind: PieceKind) -> UInt64 { kinds[kind.rawValue] & sides[side.rawValue] }
    @inline(__always) public func bitboard(_ side: Side) -> UInt64 { sides[side.rawValue] }
    @inline(__always) public var occupied: UInt64 { sides[0] | sides[1] }
    @inline(__always) public func code(at square: Square) -> UInt8 { board[square] }
    public func piece(at square: Square) -> Piece? { Piece(code: board[square]) }
    @inline(__always) public func kingSquare(_ side: Side) -> Square { bitboard(side, .king).trailingZeroBitCount }

    public var pieces: [(square: Square, piece: Piece)] {
        (0..<64).compactMap { s in piece(at: s).map { (s, $0) } }
    }

    /// All pieces of the given side that attack a square.
    @inline(__always) public func attackers(of square: Square, by side: Side, occupied occ: UInt64) -> UInt64 {
        let own = sides[side.rawValue]
        var result = Attacks.knight(square) & kinds[1]
        result |= Attacks.king(square) & kinds[5]
        result |= Attacks.pawn(square, by: side.other) & kinds[0]
        result |= Attacks.bishop(square, occ) & (kinds[2] | kinds[4])
        result |= Attacks.rook(square, occ) & (kinds[3] | kinds[4])
        return result & own
    }

    @inline(__always) public func isAttacked(_ square: Square, by side: Side) -> Bool {
        attackers(of: square, by: side, occupied: occupied) != 0
    }

    public var isCheck: Bool { isAttacked(kingSquare(sideToMove), by: sideToMove.other) }

    /// False after a pseudo-legal move that left the mover's king attacked.
    @inline(__always) public var isMoverSafe: Bool {
        let mover = sideToMove.other
        return !isAttacked(kingSquare(mover), by: sideToMove)
    }

    // MARK: Editing

    @inline(__always) mutating func put(_ code: UInt8, _ square: Square) {
        let bit = UInt64(1) << UInt64(square)
        kinds[Int(code) % 6] |= bit
        sides[code < 6 ? 0 : 1] |= bit
        board[square] = code
        key ^= Zobrist.piece(code, square)
    }

    @inline(__always) mutating func remove(_ code: UInt8, _ square: Square) {
        let bit = UInt64(1) << UInt64(square)
        kinds[Int(code) % 6] &= ~bit
        sides[code < 6 ? 0 : 1] &= ~bit
        board[square] = Position.empty
        key ^= Zobrist.piece(code, square)
    }

    @inline(__always) static func rightsKept(_ square: Square) -> UInt8 {
        switch square {
        case 0: return ~Castling.whiteQueen
        case 4: return ~(Castling.whiteKing | Castling.whiteQueen)
        case 7: return ~Castling.whiteKing
        case 56: return ~Castling.blackQueen
        case 60: return ~(Castling.blackKing | Castling.blackQueen)
        case 63: return ~Castling.blackKing
        default: return 255
        }
    }

    /// Plays a pseudo-legal move. The caller checks isMoverSafe when legality is not already known.
    public mutating func make(_ move: Move) {
        let from = move.from, to = move.to, flag = move.flag
        let code = board[from]
        let us = sideToMove
        if enPassant >= 0 {
            key ^= Zobrist.enPassant(enPassant)
            enPassant = -1
        }
        halfmoveClock += 1

        if flag == Move.Flag.enPassant {
            let victim = us == .white ? to - 8 : to + 8
            remove(board[victim], victim)
            halfmoveClock = 0
        } else if flag & 4 != 0 {
            remove(board[to], to)
            halfmoveClock = 0
        }

        remove(code, from)
        if flag & 8 != 0 {
            put(UInt8(us.rawValue * 6) + UInt8(flag & 3) + 1, to)
            halfmoveClock = 0
        } else {
            put(code, to)
            if code % 6 == 0 { halfmoveClock = 0 }
        }

        if flag == Move.Flag.castleKing {
            let rook = board[from + 3]
            remove(rook, from + 3)
            put(rook, from + 1)
        } else if flag == Move.Flag.castleQueen {
            let rook = board[from - 4]
            remove(rook, from - 4)
            put(rook, from - 1)
        }

        if castling != 0 {
            let kept = castling & Position.rightsKept(from) & Position.rightsKept(to)
            if kept != castling {
                key ^= Zobrist.castling(castling) ^ Zobrist.castling(kept)
                castling = kept
            }
        }

        if us == .black { fullmoveNumber += 1 }
        sideToMove = us.other
        key ^= Zobrist.side

        if flag == Move.Flag.doublePush { setEnPassantIfLegal((from + to) / 2) }
    }

    @inline(__always) public func making(_ move: Move) -> Position {
        var next = self
        next.make(move)
        return next
    }

    /// Passes the turn. Used only by search pruning.
    public func passing() -> Position {
        var next = self
        if next.enPassant >= 0 {
            next.key ^= Zobrist.enPassant(next.enPassant)
            next.enPassant = -1
        }
        next.sideToMove = sideToMove.other
        next.key ^= Zobrist.side
        next.halfmoveClock += 1
        return next
    }

    /// Records the en passant square only when the side to move really can capture there.
    mutating func setEnPassantIfLegal(_ square: Square) {
        var candidates = Attacks.pawn(square, by: sideToMove.other) & bitboard(sideToMove, .pawn)
        while candidates != 0 {
            let from = candidates.trailingZeroBitCount
            candidates &= candidates - 1
            if making(Move(from: from, to: square, flag: Move.Flag.enPassant)).isMoverSafe {
                enPassant = square
                key ^= Zobrist.enPassant(square)
                return
            }
        }
    }

    // MARK: Draw by material

    /// Neither side can ever give mate: bare kings, one minor piece, or bishops that all stand on one colour.
    public var hasInsufficientMaterial: Bool {
        if kinds[0] | kinds[3] | kinds[4] != 0 { return false }
        let minors = kinds[1] | kinds[2]
        if minors.nonzeroBitCount <= 1 { return true }
        if kinds[1] != 0 { return false }
        let light: UInt64 = 0x55AA_55AA_55AA_55AA
        return kinds[2] & light == 0 || kinds[2] & ~light == 0
    }

    /// True when the side has nothing that could ever mate, which turns a loss on time into a draw.
    public func cannotWin(_ side: Side) -> Bool {
        let own = sides[side.rawValue]
        if own & (kinds[0] | kinds[3] | kinds[4]) != 0 { return false }
        let minors = (own & (kinds[1] | kinds[2])).nonzeroBitCount
        return minors == 0 || (minors == 1 && (sides[side.other.rawValue] & ~kinds[5]) == 0)
    }
}

// MARK: - FEN

extension Position {
    public init?(fen: String) {
        let fields = fen.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard fields.count >= 4 else { return nil }
        self.init()
        let ranks = fields[0].split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { return nil }
        for (row, text) in ranks.enumerated() {
            var file = 0
            for character in text {
                if let skip = character.wholeNumberValue {
                    guard (1...8).contains(skip) else { return nil }
                    file += skip
                } else {
                    guard file < 8, let piece = Piece(fen: character) else { return nil }
                    put(piece.code, (7 - row) * 8 + file)
                    file += 1
                }
            }
            guard file == 8 else { return nil }
        }
        guard bitboard(.white, .king).nonzeroBitCount == 1, bitboard(.black, .king).nonzeroBitCount == 1,
              kinds[0] & 0xFF00_0000_0000_00FF == 0 else { return nil }

        switch fields[1] {
        case "w": sideToMove = .white
        case "b":
            sideToMove = .black
            key ^= Zobrist.side
        default: return nil
        }
        guard isMoverSafe else { return nil }

        if fields[2] != "-" {
            for character in fields[2] {
                let (right, king, rook, side): (UInt8, Int, Int, Side)
                switch character {
                case "K": (right, king, rook, side) = (Castling.whiteKing, 4, 7, .white)
                case "Q": (right, king, rook, side) = (Castling.whiteQueen, 4, 0, .white)
                case "k": (right, king, rook, side) = (Castling.blackKing, 60, 63, .black)
                case "q": (right, king, rook, side) = (Castling.blackQueen, 60, 56, .black)
                default: return nil
                }
                if piece(at: king) == Piece(side, .king), piece(at: rook) == Piece(side, .rook) { castling |= right }
            }
        }
        key ^= Zobrist.castling(castling)

        if fields[3] != "-" {
            guard let square = Squares.parse(fields[3]) else { return nil }
            let behind = sideToMove == .white ? square - 8 : square + 8
            let expected = sideToMove == .white ? 5 : 2
            if Squares.rank(square) == expected, piece(at: square) == nil, piece(at: behind) == Piece(sideToMove.other, .pawn) {
                setEnPassantIfLegal(square)
            }
        }
        if fields.count > 4 {
            guard let clock = Int(fields[4]), clock >= 0 else { return nil }
            halfmoveClock = clock
        }
        if fields.count > 5 {
            guard let number = Int(fields[5]), number >= 0 else { return nil }
            fullmoveNumber = max(1, number)
        }
    }

    public var fen: String {
        var rows = [String]()
        for rank in (0..<8).reversed() {
            var row = "", gap = 0
            for file in 0..<8 {
                if let piece = piece(at: rank * 8 + file) {
                    if gap > 0 { row += String(gap) }
                    gap = 0
                    row.append(piece.fenCharacter)
                } else {
                    gap += 1
                }
            }
            if gap > 0 { row += String(gap) }
            rows.append(row)
        }
        var rights = ""
        if castling & Castling.whiteKing != 0 { rights += "K" }
        if castling & Castling.whiteQueen != 0 { rights += "Q" }
        if castling & Castling.blackKing != 0 { rights += "k" }
        if castling & Castling.blackQueen != 0 { rights += "q" }
        return [
            rows.joined(separator: "/"),
            sideToMove == .white ? "w" : "b",
            rights.isEmpty ? "-" : rights,
            enPassant >= 0 ? Squares.name(enPassant) : "-",
            String(halfmoveClock),
            String(fullmoveNumber)
        ].joined(separator: " ")
    }
}
