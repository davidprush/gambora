import AppKit
import Combine
import GamboraRenderer

/// The state of the floating panels: where they stand, how they look and which is in front. It is the only place that changes the layout.
@MainActor
public final class HUDPanelManager: ObservableObject {
    enum List: Equatable { case panels, presets }

    struct Drag: Equatable {
        let id: HUDPanelID
        /// Where the panel stood when the drag began.
        let start: CGRect
        var isSnapped = false
    }

    private let settings: AppSettings
    @Published public private(set) var layout: HUDSettings
    /// The panel whose opacity and blur are being changed.
    @Published public var appearance: HUDPanelID?
    @Published var list: List?
    @Published private(set) var drag: Drag?
    /// Chat and LAN status exist only during a match.
    @Published public internal(set) var isLANMatch = false
    /// While the connection is down its panel shows itself.
    @Published public internal(set) var isReconnecting = false
    @Published private var bodies: [HUDPanelID: CGFloat] = [:]
    /// Height of the tray and launcher at the bottom edge.
    @Published private(set) var bottom: CGFloat = 0
    /// Frames of the pills, the launcher and the popovers.
    @Published private(set) var chrome: [String: CGRect] = [:]
    /// Tests set it. Otherwise the switch in System Settings counts.
    public var reducesTransparency: Bool? { didSet { objectWillChange.send() } }
    private var links: Set<AnyCancellable> = []

    public init(settings: AppSettings) {
        self.settings = settings
        layout = settings.values.hud
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &links)
    }

    // MARK: Reading

    public var isOn: Bool { layout.isOn }
    public var isSolid: Bool { reducesTransparency ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    public func isAvailable(_ id: HUDPanelID) -> Bool { isLANMatch || !id.needsLAN }

    /// The state in use, which differs from the stored one while the connection is down.
    public func mode(_ id: HUDPanelID) -> HUDPanelMode {
        let mode = layout[id].mode
        return id == .lanStatus && isForced(id) && mode != .shaded ? .expanded : mode
    }

    func isForced(_ id: HUDPanelID) -> Bool { id == .lanStatus && isLANMatch && isReconnecting }

    /// Panels that belong on the board now. The classic layout has only the chat.
    private var present: [HUDPanelID] { HUDPanelID.allCases.filter { isAvailable($0) && (isOn || $0 == .chat) } }

    /// Open and shaded panels from back to front.
    public var floating: [HUDPanelID] {
        present.filter { [.expanded, .shaded].contains(mode($0)) }.sorted { (layout[$0].order, $0.rawValue) < (layout[$1].order, $1.rawValue) }
    }

    public var minimized: [HUDPanelID] { present.filter { mode($0) == .minimized } }
    public var hidden: [HUDPanelID] { present.filter { mode($0) == .hidden } }

    /// Whether the player can see what is inside the panel.
    public func isOpen(_ id: HUDPanelID) -> Bool { present.contains(id) && mode(id) == .expanded }

    public func glass(_ id: HUDPanelID) -> HUDGlass { isSolid ? HUDGlass(opacity: 1, blur: 0) : layout[id].glass }

    // MARK: Changing panels

    private func change(_ id: HUDPanelID, _ body: (inout HUDPanelState) -> Void) {
        body(&layout[id])
        save()
    }

    private func save() { settings.values.hud = layout }

    public func setOn(_ isOn: Bool) {
        guard isOn != layout.isOn else { return }
        close()
        layout.isOn = isOn
        save()
    }

    /// Rolls the panel up to its title bar, or down again.
    public func toggleShade(_ id: HUDPanelID) {
        change(id) {
            $0.mode = $0.mode == .shaded ? .expanded : .shaded
            $0.resume = $0.mode
        }
        if appearance == id { appearance = nil }
        raise(id)
    }

    public func minimize(_ id: HUDPanelID) { put(id, .minimized) }
    public func hide(_ id: HUDPanelID) { put(id, .hidden) }

    private func put(_ id: HUDPanelID, _ mode: HUDPanelMode) {
        change(id) {
            if $0.mode == .expanded || $0.mode == .shaded { $0.resume = $0.mode }
            $0.mode = mode
        }
        if appearance == id { appearance = nil }
        if drag?.id == id { drag = nil }
        chrome["pill." + id.rawValue] = nil
    }

    /// Brings a minimized or hidden panel back where it was, open or shaded as before.
    public func restore(_ id: HUDPanelID) {
        guard [.minimized, .hidden].contains(layout[id].mode) else { return raise(id) }
        change(id) { $0.mode = $0.resume }
        chrome["pill." + id.rawValue] = nil
        raise(id)
    }

    /// For the menu, the launcher and the shortcuts.
    public func toggle(_ id: HUDPanelID) { if layout[id].mode == .hidden { restore(id) } else { hide(id) } }

    public func raise(_ id: HUDPanelID) {
        let top = HUDPanelID.allCases.map { layout[$0].order }.max() ?? 0
        guard layout[id].order < top || HUDPanelID.allCases.filter({ layout[$0].order == top }).count > 1 else { return }
        // Counting from one again keeps the numbers small for good.
        for (index, other) in HUDPanelID.allCases.filter({ $0 != id }).sorted(by: { layout[$0].order < layout[$1].order }).enumerated() { layout[other].order = index + 1 }
        change(id) { $0.order = HUDPanelID.allCases.count }
    }

    /// Opens the list of all panels above the launcher, or closes it.
    public func showLauncher() {
        appearance = nil
        list = list == .panels ? nil : .panels
    }

    // MARK: Glass

    /// Changes the look at once. Settings are written when the slider is let go.
    public func setGlass(_ glass: HUDGlass, of id: HUDPanelID, isFinal: Bool = true) {
        layout[id].glass = glass
        if isFinal { save() }
    }

    func commit() { save() }
    public func resetGlass(_ id: HUDPanelID) { setGlass(.frosted, of: id) }

    public func applyGlassToAll(from id: HUDPanelID) {
        let glass = layout[id].glass
        for other in HUDPanelID.allCases { layout[other].glass = glass }
        save()
    }

    // MARK: Presets

    /// Puts every panel into its place of the preset. Opacity and blur stay as they are.
    public func apply(_ preset: HUDPreset) {
        close()
        guard preset != .classic else { return setOn(false) }
        arrange(preset, keepsGlass: true)
        layout.isOn = true
        save()
    }

    /// Back to the present preset as it came, with the default glass.
    public func reset() {
        close()
        arrange(layout.preset, keepsGlass: false)
        save()
    }

    private func arrange(_ preset: HUDPreset, keepsGlass: Bool) {
        var fresh = HUDSettings(preset: preset)
        fresh.isOn = layout.isOn
        if keepsGlass { for id in HUDPanelID.allCases { fresh[id].glass = layout[id].glass } }
        layout = fresh
    }

    /// Closes the popovers.
    public func close() {
        appearance = nil
        list = nil
        drag = nil
    }

    // MARK: Geometry

    func area(in stage: CGSize) -> CGRect { HUDGeometry.area(stage, bottom: bottom) }

    /// Size of the open panel.
    public func fullSize(_ id: HUDPanelID) -> CGSize { CGSize(width: id.width, height: HUDGeometry.titleBar + (bodies[id] ?? id.nominalBody)) }

    public func frame(_ id: HUDPanelID, in stage: CGSize) -> CGRect {
        let area = area(in: stage), full = fullSize(id), state = layout[id]
        var rect = HUDGeometry.place(full, layout.preset.slot(of: id), in: area)
        if let x = state.x, let y = state.y { rect.origin = HUDGeometry.origin(x: x, y: y, full, in: area) }
        // A shaded panel keeps the place of its title bar.
        if mode(id) == .shaded { rect.size.height = HUDGeometry.titleBar }
        return HUDGeometry.clamp(rect, in: area)
    }

    /// Moves a panel along with the pointer. The panels around it pull unless it is dragged freely.
    public func drag(_ id: HUDPanelID, by offset: CGSize, in stage: CGSize, isFree: Bool = false) {
        if drag?.id != id {
            raise(id)
            appearance = nil
            list = nil
            drag = Drag(id: id, start: frame(id, in: stage))
        }
        guard let start = drag?.start else { return }
        move(id, to: start.offsetBy(dx: offset.width, dy: offset.height), in: stage, isFree: isFree)
    }

    public func endDrag() {
        guard drag != nil else { return }
        drag = nil
        save()
    }

    /// For the keyboard and VoiceOver.
    public func nudge(_ id: HUDPanelID, dx: CGFloat, dy: CGFloat, in stage: CGSize) {
        move(id, to: frame(id, in: stage).offsetBy(dx: dx, dy: dy), in: stage, isFree: true)
        save()
    }

    private func move(_ id: HUDPanelID, to rect: CGRect, in stage: CGSize, isFree: Bool) {
        let area = area(in: stage), others = floating.filter { $0 != id }.map { frame($0, in: stage) }
        let snapped = isFree ? rect : HUDGeometry.snap(rect, in: area, neighbours: others)
        let final = HUDGeometry.clamp(snapped, in: area)
        if drag?.id == id { drag?.isSnapped = snapped != rect }
        let share = HUDGeometry.share(final.origin, fullSize(id), in: area)
        layout[id].x = share.x
        layout[id].y = share.y
    }

    // MARK: Measured by the views

    func measured(_ id: HUDPanelID, _ height: CGFloat) { if height > 1, abs((bodies[id] ?? 0) - height) > 0.5 { bodies[id] = height } }
    func measuredBottom(_ height: CGFloat) { if abs(bottom - height) > 0.5 { bottom = height } }
    func measuredChrome(_ name: String, _ rect: CGRect?) { if chrome[name] != rect { chrome[name] = rect } }

    /// Everything the board is seen through, from back to front.
    func panes(in stage: CGSize, isLight: Bool) -> [GlassPane] {
        func pane(_ name: String, _ rect: CGRect, _ glass: HUDGlass, radius: Double) -> GlassPane {
            GlassPane(id: name, rect: rect, radius: radius, blur: glass.blur, limit: HUDContrast.limit(opacity: glass.opacity, isLight: isLight), isLight: isLight)
        }
        let fixed = isSolid ? HUDGlass(opacity: 1, blur: 0) : HUDPanelManager.chromeGlass
        return floating.map { pane($0.rawValue, frame($0, in: stage), glass($0), radius: 12) }
            + chrome.sorted { ($0.key.hasPrefix("popover") ? 1 : 0, $0.key) < ($1.key.hasPrefix("popover") ? 1 : 0, $1.key) }
                .map { pane($0.key, $0.value, fixed, radius: $0.key.hasPrefix("pill") ? $0.value.height / 2 : 12) }
    }

    /// Look of the pills, the launcher and the popovers.
    static let chromeGlass = HUDGlass(opacity: 0.86, blur: 18)
}
