import Foundation

/// Every pane that can float over the board. The raw values are stored in the settings.
public enum HUDPanelID: String, CaseIterable, Identifiable, Codable, Sendable {
    case evaluation, clocks, captured, moves, controls, camera, legend, lanStatus, chat, hint
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .evaluation: return "Evaluation"
        case .clocks: return "Clocks & Turn"
        case .captured: return "Captured"
        case .moves: return "Moves"
        case .controls: return "Game Controls"
        case .camera: return "Camera"
        case .legend: return "Legend"
        case .lanStatus: return "LAN Status"
        case .chat: return "LAN Chat"
        case .hint: return "Orbit Hint"
        }
    }

    /// The digit that shows or hides the panel together with Option and Command.
    public var key: Character? {
        guard self != .hint, let index = HUDPanelID.allCases.firstIndex(of: self) else { return nil }
        return Character(String(index + 1))
    }

    /// Panels that make sense only during a match with another Mac.
    var needsLAN: Bool { self == .lanStatus || self == .chat }

    var width: CGFloat {
        switch self {
        case .evaluation, .moves: return 252
        case .clocks, .captured: return 262
        case .controls: return 280
        case .camera: return 228
        case .legend: return 214
        case .lanStatus: return 300
        case .chat: return 296
        case .hint: return 330
        }
    }

    static let chatBody: CGFloat = 372

    /// Height below the title bar until the real content has been measured.
    var nominalBody: CGFloat {
        switch self {
        case .evaluation: return 82
        case .clocks: return 66
        case .captured: return 102
        case .moves: return 150
        case .controls: return 124
        case .camera: return 48
        case .legend: return 60
        case .lanStatus: return 62
        case .chat: return HUDPanelID.chatBody
        case .hint: return 40
        }
    }
}

public enum HUDPanelMode: String, Codable, Sendable {
    case expanded, shaded, minimized, hidden
}

/// How see-through a panel is, and how much it blurs the board behind it.
public struct HUDGlass: Equatable, Sendable {
    public static let opacityRange = 0.20...1.0
    public static let blurRange = 0.0...30.0
    public static let clear = HUDGlass(opacity: 0.20, blur: 4)
    /// The default.
    public static let frosted = HUDGlass(opacity: 0.72, blur: 18)
    public static let solid = HUDGlass(opacity: 0.90, blur: 26)
    static let presets: [(String, HUDGlass)] = [("Clear", clear), ("Frosted", frosted), ("Solid", solid)]

    public var opacity: Double
    public var blur: Double

    public init(opacity: Double, blur: Double) {
        self.opacity = HUDGlass.hold(opacity, HUDGlass.opacityRange, 0.72)
        self.blur = HUDGlass.hold(blur, HUDGlass.blurRange, 18)
    }

    private static func hold(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

/// What is remembered about one panel.
public struct HUDPanelState: Codable, Equatable, Sendable {
    public var mode: HUDPanelMode
    /// Expanded or shaded: the state a minimized or hidden panel comes back in.
    public var resume = HUDPanelMode.expanded
    /// Share of the free space to the left and above the panel. Nil until the panel is moved, so it stands in its place of the preset.
    public var x: Double?
    public var y: Double?
    public var glass = HUDGlass.frosted
    /// The panel with the highest number is in front.
    public var order = 0

    public init(mode: HUDPanelMode = .expanded) { self.mode = mode }

    private enum CodingKeys: String, CodingKey { case mode, resume, x, y, opacity, blur, order }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(mode: (try? c.decode(HUDPanelMode.self, forKey: .mode)) ?? .expanded)
        if (try? c.decode(HUDPanelMode.self, forKey: .resume)) == .shaded { resume = .shaded }
        if let x = try? c.decode(Double.self, forKey: .x), let y = try? c.decode(Double.self, forKey: .y), x.isFinite, y.isFinite {
            self.x = x
            self.y = y
        }
        glass = HUDGlass(opacity: (try? c.decode(Double.self, forKey: .opacity)) ?? .nan, blur: (try? c.decode(Double.self, forKey: .blur)) ?? .nan)
        order = (try? c.decode(Int.self, forKey: .order)) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(resume, forKey: .resume)
        try c.encodeIfPresent(x, forKey: .x)
        try c.encodeIfPresent(y, forKey: .y)
        try c.encode(glass.opacity, forKey: .opacity)
        try c.encode(glass.blur, forKey: .blur)
        try c.encode(order, forKey: .order)
    }
}

/// Arrangements to start from. Classic Docked is the layout of 1.1 and the default.
public enum HUDPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case classic, immersive, tactical, broadcast
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic: return "Classic Docked"
        case .immersive: return "Immersive"
        case .tactical: return "Tactical"
        case .broadcast: return "Broadcast / Demo"
        }
    }

    var detail: String {
        switch self {
        case .classic: return "Tabs and side panel"
        case .immersive: return "All the essentials"
        case .tactical: return "Evaluation, moves and material"
        case .broadcast: return "Clocks and camera only"
        }
    }

    func mode(of id: HUDPanelID) -> HUDPanelMode {
        switch (self, id) {
        case (_, .hint), (_, .lanStatus): return .hidden
        case (.classic, .chat), (.immersive, .chat), (.tactical, .chat): return .minimized
        case (.classic, .captured), (.classic, .legend), (.immersive, .captured), (.immersive, .legend): return .minimized
        case (.classic, _), (.immersive, _): return .expanded
        case (.tactical, .controls), (.tactical, .camera), (.tactical, .legend): return .minimized
        case (.tactical, _): return .expanded
        case (.broadcast, .clocks), (.broadcast, .camera): return .expanded
        case (.broadcast, _): return .hidden
        }
    }

    /// Place of a panel that was never moved: a corner or edge, and the distance from it.
    func slot(of id: HUDPanelID) -> HUDSlot {
        switch id {
        case .clocks: return HUDSlot(.leading, .top)
        case .captured: return HUDSlot(.leading, .top, dy: 112)
        case .legend: return HUDSlot(.leading, .top, dy: 260)
        case .camera: return HUDSlot(.center, .top)
        case .lanStatus: return HUDSlot(.center, .top, dy: 90)
        case .evaluation: return HUDSlot(.trailing, .top)
        case .moves: return HUDSlot(.trailing, .top, dy: 128)
        case .controls: return HUDSlot(.trailing, .bottom)
        case .chat: return HUDSlot(.leading, .bottom)
        case .hint: return HUDSlot(.center, .bottom)
        }
    }
}

struct HUDSlot: Equatable {
    enum Across { case leading, center, trailing }
    enum Down { case top, bottom }
    var across: Across
    var down: Down
    var dy: CGFloat

    init(_ across: Across, _ down: Down, dy: CGFloat = 0) {
        self.across = across
        self.down = down
        self.dy = dy
    }
}

/// The hud entry of the settings file. Version 1.1 has none and ignores it.
public struct HUDSettings: Codable, Equatable, Sendable {
    /// The board fills the window and the panes float over it.
    public var isOn = false
    public var preset = HUDPreset.immersive
    public private(set) var panels: [HUDPanelID: HUDPanelState] = [:]

    public init(preset: HUDPreset = .immersive) {
        self.preset = preset
        for id in HUDPanelID.allCases { panels[id] = HUDPanelState(mode: preset.mode(of: id)) }
    }

    public subscript(id: HUDPanelID) -> HUDPanelState {
        get { panels[id] ?? HUDPanelState(mode: preset.mode(of: id)) }
        set { panels[id] = newValue }
    }

    private enum CodingKeys: String, CodingKey { case isOn, preset, panels }

    /// Missing or unknown entries keep their default, panel by panel.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let preset = (try? c.decode(HUDPreset.self, forKey: .preset)) ?? .immersive
        self.init(preset: preset == .classic ? .immersive : preset)
        isOn = (try? c.decode(Bool.self, forKey: .isOn)) ?? false
        guard let stored = try? c.nestedContainer(keyedBy: Name.self, forKey: .panels) else { return }
        for id in HUDPanelID.allCases {
            if let state = try? stored.decode(HUDPanelState.self, forKey: Name(id.rawValue)) { panels[id] = state }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isOn, forKey: .isOn)
        try c.encode(preset, forKey: .preset)
        var stored = c.nestedContainer(keyedBy: Name.self, forKey: .panels)
        for (id, state) in panels { try stored.encode(state, forKey: Name(id.rawValue)) }
    }

    private struct Name: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ text: String) { stringValue = text }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

/// Where panels may stand. All of it is plain arithmetic, with the origin at the top left.
public enum HUDGeometry {
    /// Panels never come closer to the edge than this.
    public static let margin: CGFloat = 8
    /// Distance from the edge that panels snap to, and the place of the presets.
    public static let guide: CGFloat = 16
    /// Space between two panels that stand side by side.
    public static let gap: CGFloat = 8
    public static let snapDistance: CGFloat = 12
    public static let titleBar: CGFloat = 32

    /// The part of the stage that panels may use. The bottom keeps room for the tray and the launcher.
    public static func area(_ stage: CGSize, bottom: CGFloat = 0) -> CGRect {
        CGRect(x: margin, y: margin, width: max(1, stage.width - margin * 2), height: max(1, stage.height - margin * 2 - bottom))
    }

    /// Moves a panel back inside. One that is larger than the area keeps its title bar in view.
    public static func clamp(_ rect: CGRect, in area: CGRect) -> CGRect {
        var rect = rect
        rect.origin.x = max(area.minX, min(rect.minX, area.maxX - rect.width))
        rect.origin.y = max(area.minY, min(rect.minY, area.maxY - rect.height))
        return rect
    }

    /// Pulls a panel to the edges of the area and of the panels near it, each direction by itself.
    public static func snap(_ rect: CGRect, in area: CGRect, neighbours: [CGRect], within distance: CGFloat = snapDistance) -> CGRect {
        let inner = area.insetBy(dx: guide - margin, dy: guide - margin)
        var columns = [inner.minX, inner.maxX - rect.width], rows = [inner.minY, inner.maxY - rect.height]
        for other in neighbours {
            // A panel far away in the other direction does not pull.
            let reach = gap + distance
            if rect.minY < other.maxY + reach, other.minY < rect.maxY + reach { columns += [other.minX, other.maxX - rect.width, other.maxX + gap, other.minX - gap - rect.width] }
            if rect.minX < other.maxX + reach, other.minX < rect.maxX + reach { rows += [other.minY, other.maxY - rect.height, other.maxY + gap, other.minY - gap - rect.height] }
        }
        func nearest(_ value: CGFloat, _ lines: [CGFloat]) -> CGFloat {
            guard let line = lines.min(by: { abs($0 - value) < abs($1 - value) }), abs(line - value) <= distance else { return value }
            return line
        }
        var snapped = rect
        snapped.origin.x = nearest(rect.minX, columns)
        snapped.origin.y = nearest(rect.minY, rows)
        return snapped
    }

    static func place(_ size: CGSize, _ slot: HUDSlot, in area: CGRect) -> CGRect {
        let inner = area.insetBy(dx: guide - margin, dy: guide - margin)
        let x: CGFloat
        switch slot.across {
        case .leading: x = inner.minX
        case .center: x = area.midX - size.width / 2
        case .trailing: x = inner.maxX - size.width
        }
        return CGRect(origin: CGPoint(x: x, y: slot.down == .top ? inner.minY + slot.dy : inner.maxY - slot.dy - size.height), size: size)
    }

    /// The free space a panel can travel through. It never gets too small to divide by.
    private static func travel(_ length: CGFloat, _ used: CGFloat) -> CGFloat { max(40, length - used) }

    /// Position as shares of the free space, so a panel at an edge stays there in a window of another size.
    static func share(_ origin: CGPoint, _ size: CGSize, in area: CGRect) -> (x: Double, y: Double) {
        ((origin.x - area.minX) / travel(area.width, size.width), (origin.y - area.minY) / travel(area.height, size.height))
    }

    static func origin(x: Double, y: Double, _ size: CGSize, in area: CGRect) -> CGPoint {
        CGPoint(x: area.minX + x * travel(area.width, size.width), y: area.minY + y * travel(area.height, size.height))
    }
}

/// Keeps text readable on glass of any opacity over any square.
enum HUDContrast {
    /// Tint of the glass and the brightest or darkest ground the text allows, as grey levels in sRGB.
    private static let dark = (tint: 0.10, ground: 0.315), light = (tint: 1.0, ground: 0.735)

    /// Linear luminance the picture behind the tint may reach.
    static func limit(opacity: Double, isLight: Bool) -> Double {
        let look = isLight ? light : dark
        guard opacity < 0.999 else { return isLight ? 0 : 1 }
        let grey = (look.ground - opacity * look.tint) / (1 - opacity)
        return linear(min(max(grey, 0), 1))
    }

    static func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    static func ratio(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
}
