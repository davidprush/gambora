import SwiftUI

/// The HUD page of Settings: opacity and blur of every panel in one list.
struct HUDSettingsPage: View {
    @ObservedObject var hud: HUDPanelManager
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Toggle("Fullscreen board with floating panels", isOn: Binding(get: { hud.isOn }, set: { hud.setOn($0) })).toggleStyle(SwitchStyle())
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Panel").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Opacity").frame(width: 162, alignment: .leading)
                    Text("Blur").frame(width: 162, alignment: .leading)
                }
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.muted).padding(.vertical, 7)
                ForEach(HUDPanelID.allCases) { id in
                    Divider().overlay(palette.border)
                    row(id)
                }
            }
            .padding(.horizontal, 12)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
            HStack(spacing: 10) {
                Text(hud.isSolid ? "Reduce Transparency is on in macOS, so panels are solid." : "F changes between both layouts.").font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer()
                Button("Reset Layout") { hud.reset() }.buttonStyle(.app).help("Places, opacity and blur of all panels")
            }
        }
    }

    private func row(_ id: HUDPanelID) -> some View {
        let glass = hud.layout[id].glass
        return HStack(spacing: 12) {
            Text(id.title).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
            slider(id, "Opacity", glass.opacity, HUDGlass.opacityRange, 0.01, "\(Int((glass.opacity * 100).rounded()))%") { HUDGlass(opacity: $0, blur: glass.blur) }
            slider(id, "Blur", glass.blur, HUDGlass.blurRange, 1, "\(Int(glass.blur.rounded())) pt") { HUDGlass(opacity: glass.opacity, blur: $0) }
        }
        .frame(height: 31)
        .disabled(hud.isSolid)
        .opacity(hud.isSolid ? 0.5 : 1)
    }

    private func slider(_ id: HUDPanelID, _ title: String, _ value: Double, _ range: ClosedRange<Double>, _ step: Double, _ text: String, _ make: @escaping (Double) -> HUDGlass) -> some View {
        HStack(spacing: 6) {
            Track(value: Binding(get: { value }, set: { hud.setGlass(make($0), of: id, isFinal: false) }), range: range, step: step, label: "\(title) of \(id.title)") { hud.commit() }
            Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.secondary).frame(width: 40, alignment: .trailing)
        }
        .frame(width: 162)
    }
}
