import SwiftUI

/// The bottom edge: pills of the minimized panels on the left, and the launcher in the middle.
struct HUDDock: View {
    @ObservedObject var model: AppModel
    @ObservedObject var hud: HUDPanelManager
    @ObservedObject var chat: LANChatModel
    let stage: CGSize
    @Environment(\.palette) private var palette
    @State private var dockWidth: CGFloat = 430

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            VStack(spacing: 8) {
                // The classic layout has its orbit hint in this corner.
                if hud.isOn, let list = hud.list { HUDList(list: list, hud: hud).chrome("popover.list", hud) }
                if hud.isOn { launcher.chrome("dock", hud).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { dockWidth = $0 } }
            }
            .padding(.bottom, 12)
            Flow(spacing: 8) { ForEach(hud.minimized) { pill($0) } }
                .frame(width: max(120, hud.isOn ? (stage.width - dockWidth) / 2 - 32 : stage.width - 32), alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    hud.measuredBottom(hud.isOn ? max(height, 42) + 8 : height > 1 ? height + 50 : 42)
                }
                .padding(.leading, 16)
                .padding(.bottom, hud.isOn ? 16 : 56)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: stage.width, height: stage.height)
    }

    private func pill(_ id: HUDPanelID) -> some View {
        Button { hud.restore(id) } label: {
            HStack(spacing: 7) {
                Grip()
                Text(id.title).font(.system(size: 12, weight: .semibold))
                if id == .chat {
                    if chat.unread > 0 { Badge(count: chat.unread) } else { Text(model.link.isUp ? "Ready" : model.link.title).foregroundStyle(palette.secondary) }
                } else { Text(model.summary(id)).monospacedDigit().foregroundStyle(palette.secondary) }
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(height: 32)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .chrome("pill." + id.rawValue, hud, isPill: true)
        .overlay { if id == .chat, chat.unread > 0 { Capsule().strokeBorder(palette.accent, lineWidth: 1.5).allowsHitTesting(false) } }
        .contextMenu {
            Button("Restore") { hud.restore(id) }
            Button("Hide") { hud.hide(id) }
        }
        .help("Click to restore \(id.title)")
        .accessibilityLabel("\(id.title), minimized\(id == .chat && chat.unread > 0 ? ", \(chat.unread) unread" : "")")
        .accessibilityHint("Restores the panel")
        .transition(.scale(scale: 0.8).combined(with: .opacity).animation(.easeOut(duration: BoardController.glassSeconds)))
    }

    private var launcher: some View {
        let hidden = hud.hidden, unread = hidden.contains(.chat) ? chat.unread : 0
        return HStack(spacing: 6) {
            Button { model.toggleHUD() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 10, weight: .bold))
                    Text("Exit Fullscreen")
                    Text("F").font(.system(size: 10, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1.5).background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                }
                .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
            }
            .help("Back to the classic layout (F)")
            .accessibilityLabel("Exit Fullscreen")
            separator
            opener("HUD Panels", .panels, icon: "square.grid.2x2.fill", badge: unread).help("Show, hide and restore panels (⌥⌘L)")
            opener(hud.layout.preset.title, .presets, icon: nil, badge: 0).help("Layout presets")
            if let first = hidden.first, stage.width > 1180 {
                separator
                Button { if hidden.count == 1 { hud.restore(first) } else { open(.panels) } } label: {
                    Text(hidden.count == 1 ? "\(first.title) · hidden" : "\(hidden.count) hidden").font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary)
                        .padding(.horizontal, 10).frame(height: 28)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .contentShape(Rectangle())
                }
                .help(hidden.count == 1 ? "Bring it back" : "Show the list of panels")
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
        .fixedSize()
        .padding(6)
    }

    private var separator: some View { Rectangle().fill(palette.secondary.opacity(0.3)).frame(width: 1, height: 18).padding(.horizontal, 3) }

    private func open(_ list: HUDPanelManager.List) {
        hud.appearance = nil
        hud.list = hud.list == list ? nil : list
    }

    private func opener(_ title: String, _ list: HUDPanelManager.List, icon: String?, badge: Int) -> some View {
        let isOpen = hud.list == list
        return Button { open(list) } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11)) }
                Text(title)
                if badge > 0 { Badge(count: badge) }
                if icon == nil { Image(systemName: isOpen ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .bold)) }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(isOpen ? palette.accent.opacity(0.35) : palette.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
    }
}

/// Opens above the launcher: all panels, or all presets.
private struct HUDList: View {
    let list: HUDPanelManager.List
    @ObservedObject var hud: HUDPanelManager
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch list {
            case .panels:
                ForEach(HUDPanelID.allCases.filter { hud.isAvailable($0) }) { id in
                    let mode = hud.mode(id)
                    row(id.title, words(mode), icon: mode == .hidden ? "eye.slash" : mode == .minimized ? "minus.circle" : "checkmark.circle.fill",
                        isStrong: mode == .expanded || mode == .shaded, key: id.key.map { "⌥⌘\($0)" }) {
                        if mode == .minimized { hud.restore(id) } else { hud.toggle(id) }
                    }
                }
            case .presets:
                ForEach([HUDPreset.immersive, .tactical, .broadcast, .classic]) { preset in
                    row(preset.title, preset.detail, icon: preset == hud.layout.preset ? "checkmark.circle.fill" : "circle", isStrong: preset == hud.layout.preset, key: preset == .classic ? "F" : nil) { hud.apply(preset) }
                }
                Rectangle().fill(palette.secondary.opacity(0.25)).frame(height: 1).padding(.vertical, 4)
                row("Reset Layout", "Places, opacity and blur", icon: "arrow.counterclockwise", isStrong: false, key: "⌥⌘0") { hud.reset() }
            }
        }
        .padding(8)
        .frame(width: 330)
    }

    private func words(_ mode: HUDPanelMode) -> String {
        switch mode {
        case .expanded: return "Open"
        case .shaded: return "Shaded"
        case .minimized: return "Minimized"
        case .hidden: return "Hidden"
        }
    }

    private func row(_ title: String, _ detail: String, icon: String, isStrong: Bool, key: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(isStrong ? palette.link : palette.secondary).frame(width: 16)
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(palette.secondary)
                Spacer(minLength: 0)
                if let key { Text(key).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.secondary) }
            }
            .lineLimit(1)
            .padding(.horizontal, 8).frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Lines of pills that grow upwards from the bottom edge.
private struct Flow: Layout {
    var spacing: CGFloat

    private func lines(_ width: CGFloat, _ subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [], used: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if lines.isEmpty || used + spacing + size.width > width {
                lines.append([(index, size)])
                used = size.width
            } else {
                lines[lines.count - 1].append((index, size))
                used += spacing + size.width
            }
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity, lines = lines(width, subviews)
        let height = lines.reduce(0) { $0 + ($1.map(\.size.height).max() ?? 0) } + spacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: width.isFinite ? width : lines.map { $0.reduce(0) { $0 + $1.size.width + spacing } }.max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var bottom = bounds.maxY
        for line in lines(bounds.width, subviews) {
            let height = line.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: bottom - height), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            bottom -= height + spacing
        }
    }
}
