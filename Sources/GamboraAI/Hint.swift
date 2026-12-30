import Foundation
import GamboraCore

/// A three-step progressive hint ladder derived strictly from engine analysis of the current position.
public struct HintLadder: Sendable, Equatable {
    public let step1Question: String
    public let step2PieceSquare: Square
    public let step2Prompt: String
    public let step3Move: Move
    public let step3SAN: String
    public let step3Reason: String

    public init(hint: Hint, in position: Position) {
        let piece = position.piece(at: hint.move.from)
        let pieceName = piece?.kind.name.lowercased() ?? "piece"
        let fromName = Squares.name(hint.move.from)
        let toName = Squares.name(hint.move.to)
        switch hint.motif {
        case .mate:
            step1Question = "Can you spot a forcing checkmate sequence against the enemy king?"
        case .fork:
            step1Question = "Can one of your pieces attack two valuable targets at the same time?"
        case .hangingPiece:
            step1Question = "Is there an undefended enemy piece you can capture safely?"
        case .skewer:
            step1Question = "Can you attack a high-value piece so moving it exposes another behind it?"
        case .backRank:
            step1Question = "Is the enemy king trapped on the back rank?"
        case .pin:
            step1Question = "Can you pin an enemy piece against a more valuable piece behind it?"
        case .defend:
            step1Question = "One of your pieces is under threat — how can you save or defend it?"
        case .wins:
            step1Question = "Look for a capture that wins material."
        case .promotion:
            step1Question = "Can a pawn advance to promote?"
        case .check:
            step1Question = "Can you give check to gain time or restrict the enemy king?"
        case .castle:
            step1Question = "How can you tuck your king into safety and activate a rook?"
        case .develop:
            step1Question = "Which undeveloped piece can join the game actively?"
        case .trade:
            step1Question = "Look for a favorable exchange on a contested square."
        case .improve:
            step1Question = "Which piece can move to a stronger, more active square?"
        }
        step2PieceSquare = hint.move.from
        step2Prompt = "Look closely at your \(pieceName) on \(fromName)."
        step3Move = hint.move
        step3SAN = hint.san
        step3Reason = "\(hint.san) (\(fromName) to \(toName)): \(hint.detail)"
    }
}

/// A suggested move with the reason it works, in words.
public struct Hint: Sendable, Equatable {
    public enum Motif: String, Sendable, Codable {
        case mate, fork, hangingPiece, skewer, backRank, wins, promotion, pin, defend, check, castle, develop, trade, improve
    }

    public let move: Move
    public let san: String
    public let motif: Motif
    public let headline: String
    public let detail: String
    /// White-positive score after best play, and the gain for the side to move over the present material balance.
    public let score: Int
    public let swing: Int
    public let line: [String]

    /// The result score is white positive, as ChessAI.analyse returns it.
    public init(position: Position, result: SearchResult) {
        let move = result.move
        let us = position.sideToMove
        let sign = us == .white ? 1 : -1
        let after = position.making(move)
        let piece = position.piece(at: move.from)!
        let notation = position.san(move)
        self.move = move
        san = notation
        score = result.score
        swing = result.score * sign - Evaluation.score(position) * sign

        var words = [String](), walker = position
        for step in result.line.prefix(5) {
            guard walker.legalMoves().contains(step) else { break }
            words.append(walker.san(step))
            walker.make(step)
        }
        line = words
        let follow = words.count > 1 ? " Best line: " + words.joined(separator: " ") + "." : ""

        let targets = Hint.targets(of: move.to, in: after, by: us)
        let name = piece.kind.name
        let square = Squares.name(move.to)
        let mate = Searcher.mateDistance(result.score * sign)
        let isBackRank = Hint.isBackRankCheck(move: move, after: after, by: us)

        if let mate, mate > 0 {
            // Keep the 1.3.0 mate wording and motif; the ladder still asks the back-rank question.
            motif = .mate
            headline = mate == 1 ? "\(notation) is checkmate" : "\(notation) forces mate in \(mate)"
            detail = mate == 1 ? "The king has no escape square, and the check cannot be blocked or captured." : "Every defence loses the king." + follow
        } else if targets.count >= 2 {
            let names = targets.prefix(2).map(\.name)
            motif = .fork
            headline = "\(notation) forks \(names[0]) & \(names[1])"
            detail = "The \(name.lowercased()) on \(square) attacks both at once, and only one can be saved." + follow
        } else if let kind = move.promotion {
            motif = .promotion
            headline = "\(notation) makes a \(kind.name.lowercased())"
            detail = "The pawn reaches the last rank." + follow
        } else if move.isCapture, let victim = move.isEnPassant ? .pawn : position.piece(at: move.to)?.kind {
            let guarded = after.attackers(of: move.to, by: us.other, occupied: after.occupied) != 0
            if !guarded || victim.points > piece.kind.points {
                // Same motif and headline as 1.3.0. The ladder treats an undefended victim as a hanging piece.
                motif = !guarded ? .hangingPiece : .wins
                headline = "\(notation) wins a \(victim.name.lowercased())"
                detail = (guarded ? "The \(victim.name.lowercased()) is worth more than the \(name.lowercased()) that takes it." : "The \(victim.name.lowercased()) on \(square) is undefended.") + follow
            } else {
                motif = .trade
                headline = "\(notation) trades on \(square)"
                detail = "The exchange leaves you with the better position." + follow
            }
        } else if let skewered = Hint.skewer(from: move.to, in: after, by: us) {
            motif = .skewer
            headline = "\(notation) skewers the \(skewered.front.name.lowercased())"
            detail = "Attacking the \(skewered.front.name.lowercased()) forces it to move and exposes the \(skewered.back.name.lowercased()) behind it." + follow
        } else if let pinned = Hint.pin(from: move.to, in: after, by: us) {
            motif = .pin
            headline = "\(notation) pins the \(pinned.front.name.lowercased())"
            detail = "Moving the \(pinned.front.name.lowercased()) would expose the \(pinned.back.name.lowercased()) behind it." + follow
        } else if let saved = Hint.savedThreatenedPiece(before: position, after: after, move: move, by: us) {
            motif = .defend
            headline = "\(notation) saves your \(saved.kind.name.lowercased())"
            detail = "Your \(saved.kind.name.lowercased()) on \(Squares.name(saved.square)) was under attack and is now safe or defended." + follow
        } else if isBackRank {
            motif = .backRank
            headline = "\(notation) threatens the back rank"
            detail = "The \(name.lowercased()) checks the king along the back rank." + follow
        } else if after.isCheck {
            motif = .check
            headline = "\(notation) gives check"
            detail = "The king must answer first, which gains time." + follow
        } else if move.isCastle {
            motif = .castle
            headline = "\(notation) castles"
            detail = "The king moves to safety and the rook joins the game." + follow
        } else if [.knight, .bishop].contains(piece.kind), Squares.rank(move.from) == (us == .white ? 0 : 7) {
            motif = .develop
            headline = "\(notation) develops the \(name.lowercased())"
            detail = "The \(name.lowercased()) leaves the back rank for \(square)." + follow
        } else {
            motif = .improve
            headline = "\(notation) is the best move"
            detail = "No tactic here. The search prefers the \(name.lowercased()) on \(square)." + follow
        }
    }

    public func ladder(in position: Position) -> HintLadder {
        HintLadder(hint: self, in: position)
    }

    /// Enemy pieces that the piece on a square really threatens: the king, a more valuable piece, or an undefended one.
    static func targets(of square: Square, in position: Position, by us: Side) -> [PieceKind] {
        guard let piece = position.piece(at: square) else { return [] }
        let occ = position.occupied, them = us.other
        var takers = position.attackers(of: square, by: them, occupied: occ)
        let guarded = position.attackers(of: square, by: us, occupied: occ) != 0
        while takers != 0 {
            let taker = takers.trailingZeroBitCount
            takers &= takers - 1
            let kind = position.piece(at: taker)!.kind
            if kind == .king ? !guarded : (!guarded || kind.points <= piece.kind.points) { return [] }
        }
        let reach: UInt64
        switch piece.kind {
        case .pawn: reach = Attacks.pawn(square, by: us)
        case .knight: reach = Attacks.knight(square)
        case .bishop: reach = Attacks.bishop(square, occ)
        case .rook: reach = Attacks.rook(square, occ)
        case .queen: reach = Attacks.queen(square, occ)
        case .king: reach = Attacks.king(square)
        }
        var found = [PieceKind]()
        var hits = reach & position.bitboard(them)
        while hits != 0 {
            let target = hits.trailingZeroBitCount
            hits &= hits - 1
            let kind = position.piece(at: target)!.kind
            let loose = position.attackers(of: target, by: them, occupied: occ) == 0
            if kind == .king || kind.points > piece.kind.points || (loose && kind != .pawn) { found.append(kind) }
        }
        return found.sorted { $0.rawValue > $1.rawValue }
    }

    static func pin(from square: Square, in position: Position, by us: Side) -> (front: PieceKind, back: PieceKind)? {
        guard let piece = position.piece(at: square), [.bishop, .rook, .queen].contains(piece.kind) else { return nil }
        let occ = position.occupied, enemy = position.bitboard(us.other)
        func reach(_ occupied: UInt64) -> UInt64 {
            switch piece.kind {
            case .bishop: return Attacks.bishop(square, occupied)
            case .rook: return Attacks.rook(square, occupied)
            default: return Attacks.queen(square, occupied)
            }
        }
        let direct = reach(occ)
        var fronts = direct & enemy
        while fronts != 0 {
            let front = fronts.trailingZeroBitCount
            fronts &= fronts - 1
            var behind = reach(occ & ~(1 << UInt64(front))) & ~direct & enemy
            while behind != 0 {
                let back = behind.trailingZeroBitCount
                behind &= behind - 1
                let a = position.piece(at: front)!.kind, b = position.piece(at: back)!.kind
                if a != .pawn, a != .king, b == .king || (b == .queen && a.points < 9) { return (a, b) }
            }
        }
        return nil
    }

    static func skewer(from square: Square, in position: Position, by us: Side) -> (front: PieceKind, back: PieceKind)? {
        guard let piece = position.piece(at: square), [.bishop, .rook, .queen].contains(piece.kind) else { return nil }
        let occ = position.occupied, enemy = position.bitboard(us.other)
        func reach(_ occupied: UInt64) -> UInt64 {
            switch piece.kind {
            case .bishop: return Attacks.bishop(square, occupied)
            case .rook: return Attacks.rook(square, occupied)
            default: return Attacks.queen(square, occupied)
            }
        }
        let direct = reach(occ)
        var fronts = direct & enemy
        while fronts != 0 {
            let front = fronts.trailingZeroBitCount
            fronts &= fronts - 1
            var behind = reach(occ & ~(1 << UInt64(front))) & ~direct & enemy
            while behind != 0 {
                let back = behind.trailingZeroBitCount
                behind &= behind - 1
                let a = position.piece(at: front)!.kind, b = position.piece(at: back)!.kind
                let aVal = a == .king ? 100 : a.points
                if aVal > b.points, b != .pawn { return (a, b) }
            }
        }
        return nil
    }

    static func isBackRankCheck(move: Move, after: Position, by us: Side) -> Bool {
        guard after.isCheck else { return false }
        let enemyKing = after.kingSquare(us.other)
        let backRank = us == .white ? 7 : 0
        guard Squares.rank(enemyKing) == backRank, Squares.rank(move.to) == backRank else { return false }
        return after.piece(at: move.to)?.kind == .rook || after.piece(at: move.to)?.kind == .queen
    }

    static func savedThreatenedPiece(before: Position, after: Position, move: Move, by us: Side) -> (square: Square, kind: PieceKind)? {
        let them = us.other
        let occBefore = before.occupied
        let occAfter = after.occupied
        // Check if the moved piece itself was hanging or attacked by a cheaper piece and is now safe.
        if let moved = before.piece(at: move.from), moved.kind != .pawn, moved.kind != .king {
            let attackedBefore = before.attackers(of: move.from, by: them, occupied: occBefore)
            let defendedBefore = before.attackers(of: move.from, by: us, occupied: occBefore)
            let wasThreatened = attackedBefore != 0 && (defendedBefore == 0 || cheaperAttacker(attackedBefore, than: moved.kind, in: before))
            let attackedAfter = after.attackers(of: move.to, by: them, occupied: occAfter)
            let defendedAfter = after.attackers(of: move.to, by: us, occupied: occAfter)
            let safeAfter = attackedAfter == 0 || (defendedAfter != 0 && !cheaperAttacker(attackedAfter, than: moved.kind, in: after))
            if wasThreatened && safeAfter { return (move.from, moved.kind) }
        }
        // Check if another friendly piece was hanging and is now defended.
        for (sq, piece) in before.pieces where piece.side == us && piece.kind != .pawn && piece.kind != .king && sq != move.from {
            let attackedBefore = before.attackers(of: sq, by: them, occupied: occBefore)
            let defendedBefore = before.attackers(of: sq, by: us, occupied: occBefore)
            if attackedBefore != 0 && defendedBefore == 0 {
                let defendedAfter = after.attackers(of: sq, by: us, occupied: occAfter)
                let attackedAfter = after.attackers(of: sq, by: them, occupied: occAfter)
                if defendedAfter != 0 || attackedAfter == 0 { return (sq, piece.kind) }
            }
        }
        return nil
    }

    private static func cheaperAttacker(_ mask: UInt64, than kind: PieceKind, in position: Position) -> Bool {
        var bits = mask
        while bits != 0 {
            let sq = bits.trailingZeroBitCount
            bits &= bits - 1
            if let k = position.piece(at: sq)?.kind, k != .king, k.points < kind.points { return true }
        }
        return false
    }
}
