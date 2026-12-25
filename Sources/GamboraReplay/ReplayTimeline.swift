import Foundation
import GamboraAI
import GamboraCore

/// Playback state for the move slider. The value counts moves, and its fraction is how far the next move has travelled.
public struct ReplayTimeline: Equatable, Sendable {
    public static let speeds: [Double] = [0.5, 1, 2, 4]
    /// Seconds per move at 1x. The piece moves during the first part and then rests.
    public static let secondsPerMove = 1.1
    static let motionShare = 0.62

    public let game: Game
    public private(set) var value: Double = 0
    public var isPlaying = false
    public var speed: Double = 1

    public init(game: Game, ply: Int = 0) {
        self.game = game
        value = Double(min(max(0, ply), game.moves.count))
    }

    public var count: Int { game.moves.count }
    /// The last completed move count.
    public var ply: Int { min(count, Int(value + 1e-9)) }
    public var isAtEnd: Bool { value >= Double(count) }

    /// Moves whose piece stands on its square, counting the one in flight once it has touched down.
    public var landed: Int { value - Double(ply) >= ReplayTimeline.motionShare - 1e-9 && ply < count ? ply + 1 : ply }

    /// The move shown as current: the one in flight, or the last one completed.
    public var currentMoveIndex: Int? {
        let inFlight = value - Double(ply) > 1e-9
        return inFlight ? ply : (ply > 0 ? ply - 1 : nil)
    }

    /// What the board should draw: a position, and the move under way with its progress from 0 to 1.
    public var frame: (before: Position, move: PlayedMove?, progress: Double) {
        let fraction = value - Double(ply)
        guard ply < count, fraction > 1e-9 else { return (game.positions[ply], nil, 0) }
        return (game.positions[ply], game.moves[ply], min(1, fraction / ReplayTimeline.motionShare))
    }

    /// Moves the slider. Playback stops, so a drag always wins.
    public mutating func scrub(to newValue: Double) {
        isPlaying = false
        value = min(max(0, newValue), Double(count))
    }

    /// Rests on a whole move after a drag.
    public mutating func settle() { value = value.rounded() }

    public mutating func jump(to ply: Int) { scrub(to: Double(ply)) }
    public mutating func stepBack() { scrub(to: value > Double(ply) ? Double(ply) : Double(ply - 1)) }

    /// Plays one move with its animation and then stops.
    public mutating func stepForward() {
        guard !isAtEnd else { return }
        isPlaying = false
        stepTarget = ply + 1
    }

    private var stepTarget: Int?
    public var isMoving: Bool { isPlaying || stepTarget != nil }

    public mutating func togglePlay() {
        stepTarget = nil
        if isPlaying { isPlaying = false } else {
            if isAtEnd { value = 0 }
            isPlaying = count > 0
        }
    }

    /// Advances by real time. Returns true when the board needs drawing.
    @discardableResult
    public mutating func tick(_ seconds: Double) -> Bool {
        guard isMoving else { return false }
        let limit = Double(stepTarget ?? count)
        value = min(limit, value + max(0, seconds) * speed / ReplayTimeline.secondsPerMove)
        if value >= limit {
            stepTarget = nil
            isPlaying = false
        }
        return true
    }

    /// A playable game that starts from the shown position with all earlier moves kept.
    public func branch() -> Game { game.truncated(to: Int(value.rounded(.down))) }
}
