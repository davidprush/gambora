import GamboraAI
import GamboraCore
import SwiftUI

/// The main window: a tab bar and one page that always fills the space, with no whole-window scrolling.
public struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    public init(model: AppModel) {
        self.model = model
        settings = model.settings
    }

    public var body: some View {
        Themed(mode: settings.values.theme, accent: settings.values.accent) { RootContent(model: model, settings: settings, hud: model.hud, chat: model.chat) }
            .frame(minWidth: 1100, idealWidth: 1440, minHeight: 720, idealHeight: 900)
    }
}

private struct RootContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var hud: HUDPanelManager
    @ObservedObject var chat: LANChatModel
    /// In HUD mode the tabs come back while the pointer is at the top edge.
    @State private var showsTabs = false
    @Environment(\.palette) private var palette

    private var isImmersive: Bool { hud.isOn && model.tab == .play }

    var body: some View {
        VStack(spacing: 0) {
            if !isImmersive { tabs }
            // The page is the same view in both layouts, so the board in it is never made again.
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .top) { if isImmersive { edge } }
        .disabled(model.question != nil)
        .overlay { if let question = model.question { confirmation(question) } }
        .sheet(isPresented: $model.showsNewGame) { NewGameSheet(model: model, settings: settings) }
        .sheet(isPresented: $model.showsPassPlaySetup) { PassPlaySetupSheet(model: model) }
        .onChange(of: isImmersive) { showsTabs = false }
    }

    private var edge: some View {
        VStack(spacing: 0) {
            if showsTabs { tabs.background(palette.window).transition(.move(edge: .top)) } else { Color.clear.frame(height: 6) }
        }
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(model.board.isStill ? nil : .easeOut(duration: 0.18)) { showsTabs = inside } }
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(AppTab.allCases) { tab in
                    let chosen = model.tab == tab
                    Button { if tab != .learn || model.assistancePolicy.allowsLearnTab { model.tab = tab } } label: {
                        Text(tab.title).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(chosen ? palette.onAccent : palette.secondary)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(chosen ? palette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                Spacer()
                if model.opponent == .lan, !hud.isOpen(.chat) || model.tab != .play {
                    Button {
                        model.tab = .play
                        hud.restore(.chat)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
                            if chat.unread > 0 { Badge(count: chat.unread) }
                        }
                        .frame(minWidth: 30, minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open LAN Chat")
                    .accessibilityLabel("LAN Chat")
                }
                if model.tab == .play {
                    Button { model.toggleHUD() } label: {
                        Image(systemName: hud.isOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.secondary)
                            .frame(width: 30, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(hud.isOn ? "Back to the classic layout (F)" : "Board fills the window (F)")
                    .accessibilityLabel(hud.isOn ? "Exit Fullscreen" : "Fullscreen Board")
                }
                Button { model.toggleSound() } label: {
                    Image(systemName: settings.values.audio.isOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(settings.values.audio.isOn ? palette.secondary : palette.red)
                        .frame(width: 30, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(settings.values.audio.isOn ? "Mute sounds (⇧⌘M)" : "Turn sounds on (⇧⌘M)")
                .accessibilityLabel("Sound effects")
                .accessibilityValue(settings.values.audio.isOn ? "On" : "Muted")
                if model.tab == .replay { ReplayPill(replay: model.replay) } else { Pill(text: model.status, color: palette.accent) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            Divider().overlay(palette.border)
        }
    }

    private func confirmation(_ question: Question) -> some View {
        ZStack {
            Color.black.opacity(palette.isDark ? 0.45 : 0.25).contentShape(Rectangle()).onTapGesture { model.answer(.cancel) }
            Dialog {
                Text(question.title).font(.system(size: 18, weight: .bold))
                Text(question.detail).font(.system(size: 13)).foregroundStyle(palette.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if let save = question.save {
                    Button(save) { model.answer(.save) }.buttonStyle(.app(.primary, wide: true)).keyboardShortcut(.defaultAction)
                }
                HStack(spacing: 10) {
                    Button("Keep Playing") { model.answer(.cancel) }.buttonStyle(.app(.plain, wide: true)).keyboardShortcut(.cancelAction)
                    Button(question.confirm) { model.answer(.discard) }.buttonStyle(.app(.danger, wide: true))
                }
            }
            .accessibilityAddTraits(.isModal)
        }
    }

    @ViewBuilder private var page: some View {
        switch model.tab {
        case .play: PlayView(model: model, board: model.board, settings: settings, hud: hud)
        case .learn: LearnView(model: model, settings: settings)
        case .lan: LANView(model: model, settings: settings)
        case .replay: ReplayView(model: model, replay: model.replay, settings: settings) { model.isTyping = $0 }
        case .ai: AIView(model: model, settings: settings)
        }
    }
}

private struct ReplayPill: View {
    @ObservedObject var replay: ReplayModel
    @Environment(\.palette) private var palette

    var body: some View { Pill(text: replay.status, color: palette.accent) }
}

public struct NewGameSheet: View {
    let model: AppModel
    let settings: AppSettings

    public init(model: AppModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
    }

    public var body: some View {
        Themed(mode: settings.values.theme, accent: settings.values.accent) { NewGameForm(model: model, settings: settings) }
    }
}

private struct NewGameForm: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @State private var opponent = 0
    @State private var colour = 0
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Game").font(.system(size: 20, weight: .bold))
            row("Opponent") { Choices(values: [(0, "Computer"), (1, "Two players on this Mac")], selection: $opponent, label: "Opponent") }
            if opponent == 0 {
                row("Level") { Choices(values: AITier.allCases.map { ($0, $0.title) }, selection: $settings.values.tier, label: "Level") }
                row("You play") { Choices(values: [(0, "White"), (1, "Black"), (2, "Random")], selection: $colour, label: "Your colour") }
            }
            row("Clock") { Choices(values: [(0, "None"), (5, "5 min"), (10, "10 min"), (15, "15 min"), (30, "30 min")], selection: $settings.values.clockMinutes, label: "Clock") }
            if model.opponent == .lan, model.lan.engine != nil, !model.game.isOver {
                Text("Starting a new game ends the LAN match.").font(.system(size: 12)).foregroundStyle(palette.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.showsNewGame = false }.buttonStyle(.app).keyboardShortcut(.cancelAction)
                Button("Start Game") {
                    let side: Side = colour == 2 ? (Bool.random() ? .white : .black) : colour == 1 ? .black : .white
                    model.showsNewGame = false
                    model.request(opponent: opponent == 0 ? .computer : .local, side: opponent == 0 ? side : .white, minutes: settings.values.clockMinutes)
                }
                .buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(palette.card)
    }

    private func row<Control: View>(_ title: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 84, alignment: .leading)
            control()
            Spacer(minLength: 0)
        }
    }
}
