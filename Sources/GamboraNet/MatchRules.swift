import Foundation

/// Starting minutes per side, and the seconds a side gets back after each of its moves.
public struct TimeControl: Hashable, Sendable {
    /// Nil for a match without a clock.
    public let minutes: Int?
    public let increment: Int

    public init(minutes: Int?, increment: Int = 0) {
        self.minutes = minutes
        self.increment = minutes == nil ? 0 : increment
    }

    /// What a host can choose from.
    public static let presets = [TimeControl(minutes: nil), .init(minutes: 3, increment: 2), .init(minutes: 5), .init(minutes: 10), .init(minutes: 10, increment: 5),
                                 .init(minutes: 15, increment: 10), .init(minutes: 30)]

    public var title: String { minutes.map { "\($0)+\(increment)" } ?? "No clock" }
}

/// What both players agreed to. The host chooses before the match opens, and nothing can change it afterwards.
public struct MatchRules: Codable, Hashable, Sendable {
    public var minutes: Int?
    public var incrementSeconds: Int
    public var hints: Bool
    public var liveEval: Bool
    public var allowTakebacks: Bool

    public init(minutes: Int? = 10, incrementSeconds: Int = 0, hints: Bool = false, liveEval: Bool = false, allowTakebacks: Bool = false) {
        self.minutes = minutes
        self.incrementSeconds = minutes == nil ? 0 : incrementSeconds
        self.hints = hints
        self.liveEval = liveEval
        self.allowTakebacks = allowTakebacks
    }

    /// The default for a new network match: no help of any kind.
    public static let standard = MatchRules()

    /// How versions before 1.3 play: everything is allowed, and a clock has no increment.
    public static func open(minutes: Int?) -> MatchRules { MatchRules(minutes: minutes, hints: true, liveEval: true, allowTakebacks: true) }

    public var timeControl: TimeControl {
        get { TimeControl(minutes: minutes, increment: incrementSeconds) }
        set {
            minutes = newValue.minutes
            incrementSeconds = newValue.increment
        }
    }

    /// Values from the other Mac are used only within these limits.
    var isValid: Bool { minutes.map { (1...1_440).contains($0) } ?? (incrementSeconds == 0) && (0...600).contains(incrementSeconds) }

    /// The same rules without the seconds per move, for a match with a version that cannot add them.
    public var withoutIncrement: MatchRules {
        var rules = self
        rules.incrementSeconds = 0
        return rules
    }

    public var tags: [String] {
        [timeControl.title, "Hints \(hints ? "On" : "Off")", "Eval \(liveEval ? "On" : "Off")", "Undo \(allowTakebacks ? "On" : "Off")"]
    }

    public var summary: String { tags.joined(separator: " · ") }

    // MARK: Bonjour

    /// Short form for the Bonjour record, such as "10+5 h0 e0 t0", so a guest sees the rules before joining.
    var record: String { "\(minutes ?? 0)+\(incrementSeconds) h\(hints ? 1 : 0) e\(liveEval ? 1 : 0) t\(allowTakebacks ? 1 : 0)" }

    init?(record: String) {
        let parts = record.split(separator: " ", omittingEmptySubsequences: false), clock = (parts.first ?? "").split(separator: "+").map { Int($0) }
        guard parts.count == 4, clock.count == 2, let minutes = clock[0], let increment = clock[1], minutes >= 0 else { return nil }
        func flag(_ index: Int, _ letter: String) -> Bool? { parts[index] == letter + "1" ? true : parts[index] == letter + "0" ? false : nil }
        guard let hints = flag(1, "h"), let liveEval = flag(2, "e"), let takebacks = flag(3, "t") else { return nil }
        self.init(minutes: minutes == 0 ? nil : minutes, incrementSeconds: increment, hints: hints, liveEval: liveEval, allowTakebacks: takebacks)
        guard isValid, self.record == record else { return nil }
    }
}
