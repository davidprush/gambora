import GamboraCore
import GamboraRenderer
import SwiftUI

/// Everything that floats over the board. In the classic layout that is only the chat of a LAN match.
struct HUDLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var hud: HUDPanelManager
    @ObservedObject var chat: LANChatModel
    @ObservedObject var settings: AppSettings
    let stage: CGSize
    @Environment(\.palette) private var palette

    var body: some View {
        let panes = hud.panes(in: stage, isLight: !palette.isDark), order = hud.floating
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if hud.isOn, let rules = model.lockedRules {
                // Always there during a match, above the launcher and behind every panel.
                RulesBadge(rules: rules, isKept: model.isKeptByPeer).padding(.bottom, 62)
                    .frame(width: stage.width, height: stage.height, alignment: .bottom).allowsHitTesting(false).zIndex(-1)
            }
            if let drag = hud.drag {
                // Where the panel came from.
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.cyan.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .frame(width: drag.start.width, height: drag.start.height).offset(x: drag.start.minX, y: drag.start.minY).allowsHitTesting(false)
            }
            ForEach(order) { id in
                let depth = order.firstIndex(of: id) ?? 0
                FloatingHUDPanel(id: id, hud: hud, stage: stage, summary: model.summary(id, isShort: true), badge: id == .chat ? chat.unread : 0,
                                 holes: order[(depth + 1)...].map { hud.frame($0, in: stage) } + popovers) {
                    HUDPanelContent(id: id, model: model, hud: hud, chat: chat, settings: settings)
                }
                .zIndex(Double(depth))
                .transition(.opacity.animation(.easeOut(duration: BoardController.glassSeconds)))
            }
            if hud.isOn, model.opponent == .lan, model.lan.state == .connected,
               (model.lan.transport == .tailscaleDirect || (model.lan.emotes.peerSupportsEmotes && settings.values.showEmotes)) {
                PlayTogetherEmoteBar(model: model)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 64)
                    .frame(width: stage.width, height: stage.height, alignment: .bottom)
                    .zIndex(95)
            }
            HUDDock(model: model, hud: hud, chat: chat, stage: stage).zIndex(100)
            if hud.list != nil || hud.appearance != nil {
                // A click next to a popover closes it.
                Color.clear.contentShape(Rectangle()).onTapGesture { hud.close() }.zIndex(150).accessibilityHidden(true)
            }
            if let id = hud.appearance, hud.floating.contains(id) {
                let place = popover(beside: hud.frame(id, in: stage))
                HUDAppearancePopover(id: id, hud: hud).chrome("popover.appearance", hud).offset(x: place.x, y: place.y).zIndex(200)
            }
        }
        .frame(width: stage.width, height: stage.height, alignment: .topLeading)
        .coordinateSpace(.named("hud"))
        .environment(\.palette, palette.onGlass)
        .onChange(of: panes, initial: true) { old, new in
            // While a panel is dragged its glass has to stay under it.
            model.board.setGlass(new, animated: hud.drag == nil && Set(old.map(\.id)) != Set(new.map(\.id)) || isShading(old, new))
        }
    }

    private var popovers: [CGRect] { hud.chrome.filter { $0.key.hasPrefix("popover") }.map(\.value) }

    private func isShading(_ old: [GlassPane], _ new: [GlassPane]) -> Bool {
        hud.drag == nil && old.count == new.count && zip(old, new).contains { $0.id == $1.id && $0.rect.origin == $1.rect.origin && $0.rect.height != $1.rect.height }
    }

    /// Beside the panel where there is room, otherwise below it.
    private func popover(beside panel: CGRect) -> CGPoint {
        let size = hud.chrome["popover.appearance"]?.size ?? CGSize(width: HUDAppearancePopover.width, height: 226), area = hud.area(in: stage)
        var x = panel.maxX + HUDGeometry.gap, y = panel.minY
        if x + size.width > area.maxX { x = panel.minX - HUDGeometry.gap - size.width }
        if x < area.minX {
            x = panel.minX
            y = panel.maxY + HUDGeometry.gap
        }
        return HUDGeometry.clamp(CGRect(x: x, y: y, width: size.width, height: size.height), in: area).origin
    }
}

extension View {
    /// Tells the board where this piece of glass is, and gives it the common look.
    func chrome(_ name: String, _ hud: HUDPanelManager, isPill: Bool = false) -> some View { modifier(Chrome(name: name, hud: hud, isPill: isPill)) }
}

private struct Chrome: ViewModifier {
    let name: String
    let hud: HUDPanelManager
    let isPill: Bool
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: isPill ? 100 : 12, style: .continuous)
        content
            .background { shape.fill(palette.card.opacity(hud.isSolid ? 1 : HUDPanelManager.chromeGlass.opacity)) }
            .overlay { shape.strokeBorder(palette.isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.13)).allowsHitTesting(false) }
            .contentShape(shape)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("hud")) } action: { hud.measuredChrome(name, $0) }
            .onDisappear { hud.measuredChrome(name, nil) }
    }
}

/// What stands inside each panel.
struct HUDPanelContent: View {
    let id: HUDPanelID
    @ObservedObject var model: AppModel
    let hud: HUDPanelManager
    @ObservedObject var chat: LANChatModel
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    var body: some View {
        switch id {
        case .evaluation: section(.evaluation).padding(.horizontal, 12).padding(.vertical, 10)
        case .clocks: section(.players).padding(12)
        case .captured: section(.captured).padding(.horizontal, 12).padding(.vertical, 10)
        case .moves: section(.moves).padding(.vertical, 10).frame(height: 158)
        case .controls:
            VStack(spacing: 10) {
                section(.callout)
                section(.buttons)
            }
            .padding(12)
        case .camera: CameraBar(board: model.board, isPlain: true).padding(.vertical, 9).frame(maxWidth: .infinity)
        case .legend: Legend(columns: true).font(.system(size: 12, weight: .medium)).padding(12)
        case .lanStatus: LANStatus(model: model).padding(12)
        case .chat: LANChatPanel(model: model, chat: chat).frame(height: HUDPanelID.chatBody)
        case .hint: Text(PlayView.orbitHint).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondary).padding(12)
        }
    }

    private func section(_ part: GameSection.Part) -> some View { GameSection(part: part, model: model, settings: settings, inHUD: true) }
}

/// The connection of the match, and what to do when it is lost.
struct LANStatus: View {
    @ObservedObject var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isReconnecting { ReconnectNotice(model: model, isStacked: true).font(.system(size: 12, weight: .medium)) } else {
                HStack {
                    Text(model.lanOpponent).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    LANLink(model: model)
                }
                Text("Local network, encrypted").font(.system(size: 12)).foregroundStyle(palette.secondary)
                if let rules = model.lockedRules {
                    Label(rules.summary, systemImage: "lock.fill").font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(palette.text)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Connected, reconnecting or gone, with the round trip time.
struct LANLink: View {
    @ObservedObject var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        let state = model.link
        HStack(spacing: 5) {
            Circle().fill(state.isUp ? palette.green : palette.gold).frame(width: 7, height: 7)
            Text(state.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(state.isUp ? palette.green : palette.gold)
            if let latency = state.latency { Text(String(format: "%.1f ms", latency)).font(.system(size: 11)).monospacedDigit().foregroundStyle(palette.secondary) }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

extension AppModel {
    /// The connection in words. A staged match counts as connected.
    var link: (title: String, isUp: Bool, latency: Double?) {
        if isStaged { return ("Connected", true, stagedLatency) }
        switch lan.state {
        case .connected: return ("Connected", true, lan.latency)
        case .reconnecting: return ("Reconnecting", false, nil)
        default: return ("Not connected", false, nil)
        }
    }

    /// The one thing to know about a panel, for its title bar and its pill.
    /// A title bar has little room, so it shows only the running clock.
    func summary(_ id: HUDPanelID, isShort: Bool = false) -> String {
        switch id {
        case .evaluation: return evaluationText
        case .clocks:
            guard let clocks else { return game.isOver ? "Game over" : "\(game.position.sideToMove.name) to move" }
            if isShort { return GameSection.time(game.position.sideToMove == .white ? clocks.white : clocks.black) }
            return "\(GameSection.time(clocks.white)) · \(GameSection.time(clocks.black))"
        case .captured:
            let lead = materialLead
            return lead == 0 ? "Even" : "\(lead > 0 ? "White" : "Black") +\(abs(lead))"
        case .moves:
            guard let last = game.moves.last else { return "None yet" }
            let ply = game.moves.count - 1 + (game.start.sideToMove == .black ? 1 : 0), number = game.start.fullmoveNumber + ply / 2
            return "\(number)\(last.piece.side == .white ? "." : "…") \(last.san)"
        case .controls: return game.isOver ? "Game over" : "\(game.position.sideToMove.name) to move"
        case .camera: return board.preset.title
        case .legend: return "4 marks"
        case .lanStatus: return link.latency.map { String(format: "%.1f ms", $0) } ?? link.title
        case .chat: return lanOpponent
        case .hint: return ""
        }
    }
}
