import SwiftUI

/// Opacity and blur of one panel, changed while the board shows the result.
struct HUDAppearancePopover: View {
    static let width: CGFloat = 296
    let id: HUDPanelID
    @ObservedObject var hud: HUDPanelManager
    @Environment(\.palette) private var palette

    var body: some View {
        let glass = hud.layout[id].glass
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Appearance · \(id.title)").font(.system(size: 12, weight: .bold))
                Spacer()
                Text("only this panel").font(.system(size: 10.5)).foregroundStyle(palette.secondary)
            }
            .lineLimit(1)
            VStack(spacing: 9) {
                slider("Opacity", HUDGlass.opacityRange, step: 0.01, "\(Int((glass.opacity * 100).rounded()))%", ends: ("Clear 20%", "Solid 100%"), value: glass.opacity) { HUDGlass(opacity: $0, blur: glass.blur) }
                slider("Blur", HUDGlass.blurRange, step: 1, "\(Int(glass.blur.rounded())) pt", ends: ("Sharp 0 pt", "Frosted 30 pt"), value: glass.blur) { HUDGlass(opacity: glass.opacity, blur: $0) }
                HStack(spacing: 6) {
                    ForEach(HUDGlass.presets, id: \.0) { name, preset in chip(name, preset, isChosen: preset == glass) }
                    Spacer()
                }
            }
            .disabled(hud.isSolid)
            .opacity(hud.isSolid ? 0.45 : 1)
            HStack {
                Button("Reset this panel") { hud.resetGlass(id) }
                Spacer()
                Button("Apply to all panels") { hud.applyGlassToAll(from: id) }
            }
            .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.link)
            Text(hud.isSolid ? "Reduce Transparency is on in macOS, so panels are solid." : "Changes show at once. Text always stays fully opaque.")
                .font(.system(size: 10.5)).foregroundStyle(palette.secondary)
        }
        .padding(13)
        .frame(width: HUDAppearancePopover.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Appearance of \(id.title)")
    }

    private func slider(_ title: String, _ range: ClosedRange<Double>, step: Double, _ text: String, ends: (String, String), value: Double, _ make: @escaping (Double) -> HUDGlass) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold)).frame(width: 52, height: 20, alignment: .leading)
            VStack(spacing: 1) {
                Track(value: Binding(get: { value }, set: { hud.setGlass(make($0), of: id, isFinal: false) }), range: range, step: step, label: "\(title) of \(id.title)") { hud.commit() }
                HStack {
                    Text(ends.0)
                    Spacer()
                    Text(ends.1)
                }
                .font(.system(size: 9.5)).foregroundStyle(palette.secondary)
            }
            Text(text).font(.system(size: 12, weight: .medium, design: .monospaced)).frame(width: 42, height: 20, alignment: .trailing)
        }
    }

    private func chip(_ name: String, _ glass: HUDGlass, isChosen: Bool) -> some View {
        Button { hud.setGlass(glass, of: id) } label: {
            Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(isChosen ? Color.white : palette.text)
                .padding(.horizontal, 11).padding(.vertical, 4)
                .background(isChosen ? palette.accent : palette.raised.opacity(0.7), in: Capsule())
                .overlay(Capsule().strokeBorder(isChosen ? Color.clear : palette.secondary.opacity(0.35)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
