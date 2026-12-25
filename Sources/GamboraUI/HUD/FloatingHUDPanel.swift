import AppKit
import SwiftUI

/// One floating panel: a title bar to drag it by, four buttons, and the pane it carries.
struct FloatingHUDPanel<Content: View>: View {
    let id: HUDPanelID
    @ObservedObject var hud: HUDPanelManager
    let stage: CGSize
    let summary: String
    var badge = 0
    /// Frames of everything in front of this panel. It is cut out there, so text never shows through other glass.
    let holes: [CGRect]
    @ViewBuilder var content: Content
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var still

    static var space: String { "hud" }

    var body: some View {
        let frame = hud.frame(id, in: stage), isShaded = hud.mode(id) == .shaded, isDragged = hud.drag?.id == id
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous), opacity = hud.glass(id).opacity
        VStack(spacing: 0) {
            titleBar(isShaded: isShaded, isDragged: isDragged).frame(height: HUDGeometry.titleBar)
            if !isShaded {
                content
                    .frame(width: frame.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hud.measured(id, $0) }
                    .transition(.opacity)
            }
        }
        // Text stays fully opaque at any setting. On clear glass a soft edge in the colour of the glass lifts it from the board.
        .shadow(color: opacity < 0.45 ? palette.card.opacity(0.75) : .clear, radius: 1.5)
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .background { shape.fill(palette.card.opacity(opacity)) }
        .overlay { shape.strokeBorder(isDragged ? palette.accent.opacity(0.9) : palette.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)).allowsHitTesting(false) }
        .clipShape(shape)
        .contentShape(shape)
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if hud.floating.last != id { hud.raise(id) } })
        .animation(still || isDragged ? nil : .easeInOut(duration: BoardController.glassSeconds), value: isShaded)
        .clipShape(Holes(holes: holes.filter { $0.intersects(frame) }.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }))
        .offset(x: frame.minX, y: frame.minY)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(id.title) panel")
    }

    private func titleBar(isShaded: Bool, isDragged: Bool) -> some View {
        HStack(spacing: 5) {
            HStack(spacing: 5) {
                Grip()
                Text(id.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                if badge > 0 { Badge(count: badge) }
                Spacer(minLength: 0)
                if isShaded { Text(summary).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.75) }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
                    .onChanged { hud.drag(id, by: $0.translation, in: stage, isFree: NSEvent.modifierFlags.contains(.option)) }
                    .onEnded { _ in hud.endDrag() }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { hud.toggleShade(id) })
            .help("Drag to move, double-click to roll up. Hold ⌥ to place it freely.")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityAction(named: "Move Left") { hud.nudge(id, dx: -40, dy: 0, in: stage) }
            .accessibilityAction(named: "Move Right") { hud.nudge(id, dx: 40, dy: 0, in: stage) }
            .accessibilityAction(named: "Move Up") { hud.nudge(id, dx: 0, dy: -40, in: stage) }
            .accessibilityAction(named: "Move Down") { hud.nudge(id, dx: 0, dy: 40, in: stage) }
            button(isShaded ? "Open \(id.title)" : "Shade \(id.title)", isOn: isShaded) { hud.toggleShade(id) } icon: {
                Capsule().frame(width: 9, height: 2).frame(height: 9, alignment: .top)
            }
            .help(isShaded ? "Open" : "Shade: roll up to the title bar")
            button("Minimize \(id.title)") { hud.minimize(id) } icon: { Image(systemName: "minus") }
                .help("Minimize to the tray").disabled(hud.isForced(id))
            button("Appearance of \(id.title)", isOn: hud.appearance == id) {
                hud.list = nil
                hud.appearance = hud.appearance == id ? nil : id
            } icon: { Image(systemName: "slider.horizontal.3") }
                .help("Opacity and blur")
            button("Hide \(id.title)") { hud.hide(id) } icon: { Image(systemName: "xmark") }
                .help(hud.isForced(id) ? "Stays while the connection is down" : id.key.map { "Hide (⌥⌘" + String($0) + ")" } ?? "Hide").disabled(hud.isForced(id))
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .background(isDragged ? palette.accent.opacity(0.30) : palette.isDark ? Color.white.opacity(0.045) : Color.black.opacity(0.035))
        .overlay(alignment: .bottom) { if !isShaded { Rectangle().fill(palette.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.09)).frame(height: 1) } }
    }

    private func button<Icon: View>(_ label: String, isOn: Bool = false, _ action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        let icon = icon()
        return Button(action: action) {
            icon
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isOn ? Color.white : palette.text)
                .frame(width: 21, height: 21)
                .background(isOn ? palette.accent : palette.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Six dots that say "drag here".
struct Grip: View {
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 2.5) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2.2, height: 2.2) } }
            }
        }
        .foregroundStyle(palette.secondary)
        .accessibilityHidden(true)
    }
}

/// Number of messages that were not seen yet.
struct Badge: View {
    let count: Int
    @Environment(\.palette) private var palette

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 10, weight: .bold)).monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 17, minHeight: 17)
            .background(palette.accent, in: Capsule())
            .accessibilityLabel("\(count) unread")
    }
}

/// Everything but the holes.
private struct Holes: Shape {
    let holes: [CGRect]

    func path(in rect: CGRect) -> Path {
        holes.reduce(Path(rect.insetBy(dx: -1, dy: -1))) { $0.subtracting(Path(roundedRect: $1, cornerRadius: 12, style: .continuous)) }
    }
}
