import Foundation

/// One sound on its way out: what, how loud and from where.
public struct SoundCue: Equatable, Sendable {
    public let event: SoundEvent
    public let gain: Float
    public let pan: Double
}

/// Plays the app's sounds with the chosen settings.
@MainActor
public final class SoundPlayer {
    public var settings = SoundSettings() {
        didSet { if oldValue.isOn, !settings.isOn { output?.silence() } }
    }

    /// Told about every sound that passes the settings. Used by tests.
    public var onSound: ((SoundCue) -> Void)?

    private let output: SoundOutput?
    private var gate = ReplaySoundGate()
    private var previewID = 0

    /// A silent player keeps all the rules but never touches the sound hardware, and plays delayed sounds at once.
    public init(isSilent: Bool = false) { output = isSilent ? nil : SoundOutput() }

    /// Pan is the place between left and right that SoundStage gives. A replay uses the volume of another group than the board.
    public func play(_ event: SoundEvent, pan: Double = 0, after delay: Double = 0, as category: SoundCategory? = nil) {
        later(delay) { $0.sound(event, pan, category ?? event.category) }
    }

    private func later(_ delay: Double, _ action: @escaping @MainActor (SoundPlayer) -> Void) {
        if delay <= 0 || output == nil { return action(self) }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in if let self { action(self) } }
    }

    private func sound(_ event: SoundEvent, _ pan: Double, _ category: SoundCategory) {
        let gain = settings.gain(category)
        guard gain > 0.0001 else { return }
        let cue = SoundCue(event: event, gain: gain, pan: settings.isSpatial ? pan : 0)
        onSound?(cue)
        output?.play(cue, settings.profile)
    }

    /// The piece from its place on the board, and then the bell or chord that belongs to the move from the middle.
    public func play(events: [SoundEvent], pan: Double = 0, after delay: Double = 0, as category: SoundCategory? = nil) {
        for (index, event) in events.enumerated() {
            play(event, pan: event.category == .board ? pan : 0, after: delay + 0.10 * Double(index), as: category)
        }
    }

    /// Plays the sounds of one replay move, unless the last one was only just heard.
    public func playReplay(_ events: [SoundEvent], pan: Double = 0, now: Double = ProcessInfo.processInfo.systemUptime) {
        guard let first = events.first, settings.gain(.cues) > 0.0001 else { return }
        switch gate.step(at: now) {
        case .silent: return
        case .brief: play(events: [first], pan: pan, as: .cues)
        case .full: play(events: events, pan: pan, as: .cues)
        }
    }

    /// A move, a capture and a check in the chosen profile.
    public func preview() { audition([(.move, 0), (.capture, 0.48), (.check, 1.02)]) }

    /// A few sounds of one group at the volume they have in a game.
    public func preview(_ category: SoundCategory) {
        switch category {
        case .board: audition([(.move, 0), (.capture, 0.48), (.castle, 0.98)])
        case .alerts: audition([(.check, 0), (.checkmate, 1.0)])
        case .clock: audition([(.tick, 0), (.tick, 0.5), (.tick, 1.0)])
        case .cues: audition([(.select, 0), (.illegal, 0.4)])
        }
    }

    private func audition(_ line: [(event: SoundEvent, delay: Double)]) {
        previewID += 1
        let id = previewID
        output?.silence()
        for (event, delay) in line { later(delay) { if $0.previewID == id { $0.sound(event, 0, event.category) } } }
    }
}
