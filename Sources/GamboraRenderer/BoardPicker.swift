import GamboraCore

/// What a click at some point of the board would do.
public enum BoardTarget: Equatable, Sendable {
    /// Moves the selected piece to this square.
    case move(to: Square)
    /// Picks the player's own piece on this square.
    case piece(Square)

    public var square: Square {
        switch self {
        case .move(let square), .piece(let square): return square
        }
    }
}

/// The one place that decides what lies under the pointer. Hover and click both use it, so the lit square is always the one that reacts.
public enum BoardPicker {
    /// With a piece selected, a legal destination on the board comes first. Pieces standing in front of it do not count.
    /// Next comes a piece that can be captured, and only then another piece of the player's own.
    public static func target(_ hit: OrbitCamera.Hit, in position: Position, selection: Square?) -> BoardTarget? {
        if let selection {
            let moves = position.legalMoves(from: selection)
            if let square = hit.board, moves.contains(where: { $0.to == square }) { return .move(to: square) }
            if let square = hit.piece, let move = moves.first(where: { captured(by: $0, in: position) == square }) { return .move(to: move.to) }
        }
        return [hit.piece, hit.board].compactMap { $0 }.first { position.piece(at: $0)?.side == position.sideToMove }.map { .piece($0) }
    }

    /// Where the captured piece stands. In an en passant capture that is not the square the pawn moves to.
    private static func captured(by move: Move, in position: Position) -> Square? {
        guard move.isCapture else { return nil }
        return move.isEnPassant ? (position.sideToMove == .white ? move.to - 8 : move.to + 8) : move.to
    }
}
