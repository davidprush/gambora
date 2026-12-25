import Foundation

public enum GameEnd: String, Codable, Sendable, Hashable {
    case checkmate, stalemate, repetition, fiftyMoves, insufficientMaterial, resignation, timeout, agreement, abandoned

    public var title: String {
        switch self {
        case .checkmate: return "Checkmate"
        case .stalemate: return "Stalemate"
        case .repetition: return "Threefold repetition"
        case .fiftyMoves: return "50-move rule"
        case .insufficientMaterial: return "Insufficient material"
        case .resignation: return "Resignation"
        case .timeout: return "Time out"
        case .agreement: return "Draw agreed"
        case .abandoned: return "Opponent left"
        }
    }
}

public struct GameOutcome: Hashable, Sendable, Codable {
    /// Nil for a draw.
    public var winner: Side?
    public var reason: GameEnd

    public init(winner: Side?, reason: GameEnd) {
        self.winner = winner
        self.reason = reason
    }

    public var score: String {
        switch winner {
        case .white: return "1-0"
        case .black: return "0-1"
        case nil: return "1/2-1/2"
        }
    }
}

public struct PlayedMove: Hashable, Sendable {
    public let move: Move
    public let san: String
    public let piece: Piece
    public let captured: Piece?
}

/// A game from a start position: every move, every position reached, and the result under the FIDE rules.
public struct Game: Hashable, Sendable {
    public let start: Position
    public private(set) var moves: [PlayedMove] = []
    /// positions[0] is the start; positions[n] follows move n.
    public private(set) var positions: [Position]
    public private(set) var outcome: GameOutcome?

    public init(start: Position = .start) {
        self.start = start
        positions = [start]
        outcome = automaticOutcome()
    }

    public var position: Position { positions[positions.count - 1] }
    public var isOver: Bool { outcome != nil }
    public var lastMove: Move? { moves.last?.move }
    /// Hash keys of all earlier positions, for repetition checks in search.
    public var history: [UInt64] { positions.dropLast().map(\.key) }

    /// With adjudicates off, a repetition, the 50-move rule and bare material do not end the game. Those draws have to be
    /// claimed, so a recorded game may go on past them.
    @discardableResult
    public mutating func play(_ move: Move, adjudicates: Bool = true) -> Bool {
        guard outcome == nil, let piece = position.piece(at: move.from), position.legalMoves().contains(move) else { return false }
        let before = position
        let victim = move.isEnPassant ? Piece(piece.side.other, .pawn) : before.piece(at: move.to)
        moves.append(PlayedMove(move: move, san: before.san(move), piece: piece, captured: move.isCapture ? victim : nil))
        positions.append(before.making(move))
        outcome = adjudicates ? automaticOutcome() : forcedOutcome()
        return true
    }

    @discardableResult
    public mutating func play(san: String, adjudicates: Bool = true) -> Bool { position.move(san: san).map { play($0, adjudicates: adjudicates) } ?? false }

    @discardableResult
    public mutating func play(uci: String, adjudicates: Bool = true) -> Bool { position.move(uci: uci).map { play($0, adjudicates: adjudicates) } ?? false }

    @discardableResult
    public mutating func undo() -> Bool {
        guard !moves.isEmpty else { return false }
        moves.removeLast()
        positions.removeLast()
        // Play went on from this position before, so a draw that could be claimed here was not.
        outcome = forcedOutcome()
        return true
    }

    public mutating func undo(count: Int) { for _ in 0..<count { undo() } }

    /// Ends the game for a reason outside the board. A flag fall against a bare king is a draw.
    public mutating func finish(_ reason: GameEnd, loser: Side? = nil) {
        guard outcome == nil else { return }
        var winner = loser?.other
        if reason == .timeout, let side = winner, position.cannotWin(side) { winner = nil }
        outcome = GameOutcome(winner: winner, reason: reason)
    }

    /// The same game cut back to its first n moves, used to branch from a replay.
    public func truncated(to ply: Int) -> Game {
        var copy = self
        copy.outcome = nil
        copy.undo(count: max(0, moves.count - ply))
        copy.outcome = copy.forcedOutcome()
        return copy
    }

    public func captured(by side: Side) -> [PieceKind] {
        moves.compactMap { $0.captured?.side == side.other ? $0.captured?.kind : nil }.sorted { $0.rawValue > $1.rawValue }
    }

    public var repetitionCount: Int {
        let key = position.key
        return positions.reduce(0) { $0 + ($1.key == key ? 1 : 0) }
    }

    /// The draw the current position allows, if any.
    public var drawReason: GameEnd? {
        if position.hasInsufficientMaterial { return .insufficientMaterial }
        if repetitionCount >= 3 { return .repetition }
        return position.halfmoveClock >= 100 ? .fiftyMoves : nil
    }

    /// Checkmate or stalemate: no move is left.
    private func forcedOutcome() -> GameOutcome? {
        let current = position
        guard !current.hasLegalMove else { return nil }
        return current.isCheck ? GameOutcome(winner: current.sideToMove.other, reason: .checkmate) : GameOutcome(winner: nil, reason: .stalemate)
    }

    private func automaticOutcome() -> GameOutcome? { forcedOutcome() ?? drawReason.map { GameOutcome(winner: nil, reason: $0) } }
}
