import Foundation
import GamboraCore

/// A suggested move with the reason it works, in words.
public struct Hint: Sendable, Equatable {
    public enum Motif: String, Sendable { case mate, fork, wins, promotion, pin, check, castle, develop, trade, improve }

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

        if let mate, mate > 0 {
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
                motif = .wins
                headline = "\(notation) wins a \(victim.name.lowercased())"
                detail = (guarded ? "The \(victim.name.lowercased()) is worth more than the \(name.lowercased()) that takes it." : "The \(victim.name.lowercased()) on \(square) is undefended.") + follow
            } else {
                motif = .trade
                headline = "\(notation) trades on \(square)"
                detail = "The exchange leaves you with the better position." + follow
            }
        } else if let pinned = Hint.pin(from: move.to, in: after, by: us) {
            motif = .pin
            headline = "\(notation) pins the \(pinned.front.name.lowercased())"
            detail = "Moving the \(pinned.front.name.lowercased()) would expose the \(pinned.back.name.lowercased()) behind it." + follow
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

    /// Enemy pieces that the piece on a square really threatens: the king, a more valuable piece, or an undefended one.
    /// Empty when the attacker itself can be taken by something cheaper or is not protected.
    static func targets(of square: Square, in position: Position, by us: Side) -> [PieceKind] {
        guard let piece = position.piece(at: square) else { return [] }
        let occ = position.occupied, them = us.other
        var takers = position.attackers(of: square, by: them, occupied: occ)
        let guarded = position.attackers(of: square, by: us, occupied: occ) != 0
        while takers != 0 {
            let taker = takers.trailingZeroBitCount
            takers &= takers - 1
            // A king can take only an unprotected piece.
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
}
