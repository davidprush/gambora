import Foundation
import GamboraAI
import GamboraCore
import GamboraRenderer

/// All preferences in one value, stored as JSON in the user defaults.
public struct Preferences: Codable, Equatable, Sendable {
    public var theme = ThemeMode.system
    public var pieces = PieceSet.staunton
    public var board = BoardStyle.walnut
    public var shadows = ShadowQuality.high
    public var reflections = true
    public var coordinates = true

    public var proMotion = true
    public var orbitInertia = 0.55
    public var zoomInertia = 0.45
    public var flipsForBlack = true

    public var volume = 0.7
    public var clack = true
    public var chime = true

    public var legalMoves = true
    public var lastMove = true
    public var checkGlow = true
    public var glow = 1.0

    public var showsHUD = true
    public var showsEvaluation = true
    public var showsMoves = true

    public var tier = AITier.club
    public var thinkingTime = 1.5
    public var personality = Personality.balanced
    public var clockMinutes = 10
    public var playerName = "Player"

    public init() {}

    /// Missing or unknown entries keep their default, so older settings files stay readable.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<Preferences, T>) {
            if let value = (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil { self[keyPath: path] = value }
        }
        read(.theme, \.theme); read(.pieces, \.pieces); read(.board, \.board); read(.shadows, \.shadows)
        read(.reflections, \.reflections); read(.coordinates, \.coordinates); read(.proMotion, \.proMotion)
        read(.orbitInertia, \.orbitInertia); read(.zoomInertia, \.zoomInertia); read(.flipsForBlack, \.flipsForBlack)
        read(.volume, \.volume); read(.clack, \.clack); read(.chime, \.chime)
        read(.legalMoves, \.legalMoves); read(.lastMove, \.lastMove); read(.checkGlow, \.checkGlow); read(.glow, \.glow)
        read(.showsHUD, \.showsHUD); read(.showsEvaluation, \.showsEvaluation); read(.showsMoves, \.showsMoves)
        read(.tier, \.tier); read(.thinkingTime, \.thinkingTime); read(.personality, \.personality)
        read(.clockMinutes, \.clockMinutes); read(.playerName, \.playerName)
    }

    func style(isLight: Bool) -> RenderStyle {
        var style = RenderStyle()
        style.pieces = pieces
        style.board = board
        style.shadows = shadows
        style.reflections = reflections
        style.showsCoordinates = coordinates
        style.glow = Float(glow)
        style.isLight = isLight
        return style
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    static let key = "preferences"
    private let defaults: UserDefaults?

    @Published public var values: Preferences {
        didSet { if values != oldValue, let defaults, let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: AppSettings.key) } }
    }

    /// Pass nil to keep everything in memory.
    public init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        values = defaults?.data(forKey: AppSettings.key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }
}
