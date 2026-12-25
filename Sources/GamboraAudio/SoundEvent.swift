import Foundation

/// Everything in the app that makes a sound.
public enum SoundEvent: String, CaseIterable, Sendable {
    case move, capture, castle, promotion, check, checkmate, draw, gameStart, select, illegal, tick

    /// The group in Settings that this sound belongs to.
    public var category: SoundCategory {
        switch self {
        case .move, .capture, .castle, .promotion: return .board
        case .check, .checkmate, .draw, .gameStart: return .alerts
        case .select, .illegal: return .cues
        case .tick: return .clock
        }
    }
}

/// Groups of sounds with their own switch and volume.
public enum SoundCategory: String, CaseIterable, Identifiable, Sendable {
    case board, alerts, clock, cues
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .board: return "Board & Pieces"
        case .alerts: return "Alerts & Game State"
        case .clock: return "Clock & Timer"
        case .cues: return "UI & Replay Cues"
        }
    }

    public var detail: String {
        switch self {
        case .board: return "Moves, captures, castling, promotion"
        case .alerts: return "Check, checkmate, draw, game start"
        case .clock: return "Ticks in the last 10 seconds"
        case .cues: return "Selecting, illegal moves, replay"
        }
    }
}

/// A set of sounds with one character.
public enum SoundProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    case wood, slate, minimal
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wood: return "Classic Wood"
        case .slate: return "Warm Slate"
        case .minimal: return "Minimal"
        }
    }

    public var detail: String {
        switch self {
        case .wood: return "Carved wood, warm bells"
        case .slate: return "Felted stone, glassy tones"
        case .minimal: return "Quiet taps, soft tones"
        }
    }
}

/// The switch and the volume of one group.
public struct SoundChannel: Codable, Equatable, Sendable {
    public var isOn: Bool
    /// Position of the slider, from 0 to 1.
    public var volume: Double

    public init(isOn: Bool = true, volume: Double) {
        self.isOn = isOn
        self.volume = volume
    }
}

/// Everything on the Audio page of Settings. A fresh value holds the defaults.
public struct SoundSettings: Codable, Equatable, Sendable {
    public var isOn = true
    public var profile = SoundProfile.wood
    /// Position of the main volume slider, from 0 to 1.
    public var volume = 0.75
    /// Places sounds a little to the left or right, where the piece stands.
    public var isSpatial = true
    public var board = SoundChannel(volume: 1)
    public var alerts = SoundChannel(volume: 0.85)
    public var clock = SoundChannel(volume: 0.7)
    public var cues = SoundChannel(volume: 0.7)

    public init() {}

    /// Missing or unknown entries keep their default.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<SoundSettings, T>) {
            if let value = (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil { self[keyPath: path] = value }
        }
        read(.isOn, \.isOn); read(.profile, \.profile); read(.volume, \.volume); read(.isSpatial, \.isSpatial)
        read(.board, \.board); read(.alerts, \.alerts); read(.clock, \.clock); read(.cues, \.cues)
    }

    public subscript(category: SoundCategory) -> SoundChannel {
        get {
            switch category {
            case .board: return board
            case .alerts: return alerts
            case .clock: return clock
            case .cues: return cues
            }
        }
        set {
            switch category {
            case .board: board = newValue
            case .alerts: alerts = newValue
            case .clock: clock = newValue
            case .cues: cues = newValue
            }
        }
    }

    /// Main volume times group volume, from 0 to 1. A switch that is off gives 0.
    public func level(_ category: SoundCategory) -> Double {
        let channel = self[category]
        return isOn && channel.isOn ? SoundSettings.share(volume) * SoundSettings.share(channel.volume) : 0
    }

    /// The factor applied to the samples. Squaring makes a slider feel even to the ear.
    public func gain(_ category: SoundCategory) -> Float { Float(level(category) * level(category)) }

    private static func share(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
}

/// Where a square sounds from, between -1 on the left and 1 on the right.
public enum SoundStage {
    /// The edge files are this far out, so the effect stays subtle.
    public static let width = 0.4

    /// The a-file is on the left, or on the right when Black sits at the near edge.
    public static func pan(file: Int, blackAtBottom: Bool) -> Double { pan(file: file, rank: 0, yaw: blackAtBottom ? .pi : 0) }

    /// Follows a camera that has been turned around the board. Yaw is 0 on White's side and pi on Black's.
    public static func pan(file: Int, rank: Int, yaw: Double) -> Double {
        let x = Double(file) - 3.5, z = 3.5 - Double(rank), side = abs(sin(yaw)) < 1e-9 ? 0 : sin(yaw)
        return min(max((x * cos(yaw) - z * side) / 3.5, -1), 1) * width
    }
}

/// Keeps replay sounds apart. A fast drag passes many moves, and only some of them may sound.
public struct ReplaySoundGate: Sendable {
    public enum Answer: Equatable, Sendable { case silent, brief, full }

    /// Moves closer together than this stay silent.
    public static let shortestGap = 0.11
    /// Moves closer together than this lose their bell or chord.
    public static let fullGap = 0.24

    private var last = -Double.infinity

    public init() {}

    public mutating func step(at now: Double) -> Answer {
        let gap = now - last
        guard gap >= ReplaySoundGate.shortestGap else { return .silent }
        last = now
        return gap >= ReplaySoundGate.fullGap ? .full : .brief
    }
}
