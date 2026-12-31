import GamboraAI
import GamboraCore
import GamboraRenderer
import SwiftUI

struct PlayView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var board: BoardController
    @ObservedObject var settings: AppSettings
    @ObservedObject var hud: HUDPanelManager
    @Environment(\.palette) private var palette

    var body: some View {
        // Both layouts are one view tree. The board keeps its place in it, so its Metal view lives on and only gets another size.
        HStack(spacing: hud.isOn ? 0 : 14) {
            stage
            if !hud.isOn, settings.values.showsHUD { SidePanel(model: model, settings: settings).frame(width: 330) }
        }
        .padding(hud.isOn ? 0 : 14)
    }

    private var stage: some View {
        GeometryReader { geometry in
            BoardView(controller: board, preferences: settings.values)
                .overlay(alignment: .topLeading) {
                    if !hud.isOn {
                        VStack(alignment: .leading, spacing: 8) {
                            Pill(text: board.preset.caption, color: palette.cyan).background(palette.card.opacity(0.85), in: Capsule())
                            if let rules = model.lockedRules { RulesBadge(rules: rules, isKept: model.isKeptByPeer) }
                            if let oddsBadge = model.activeOdds.badgeText { Pill(text: oddsBadge, color: palette.gold).background(palette.card.opacity(0.85), in: Capsule()) }
                        }
                        .padding(16)
                    }
                }
                .overlay(alignment: .topTrailing) { if !hud.isOn { CameraBar(board: board).padding(16) } }
                .overlay(alignment: .bottomLeading) {
                    if !hud.isOn, geometry.size.width > 760 {
                        Floating { Text(PlayView.orbitHint).foregroundStyle(palette.secondary) }.padding(16)
                    }
                }
                .overlay(alignment: .bottomTrailing) { if !hud.isOn { Floating { Legend().foregroundStyle(palette.text).fixedSize(horizontal: true, vertical: false) }.padding(.horizontal, 18).padding(.vertical, 16) } }
                .overlay(alignment: .top) { if !hud.isOn, model.isReconnecting { Floating { ReconnectNotice(model: model) }.padding(.top, 62) } }
                .overlay(alignment: .bottom) {
                    if !hud.isOn, model.opponent == .lan, model.lan.state == .connected, (model.lan.transport == .tailscaleDirect || (model.lan.emotes.peerSupportsEmotes && settings.values.showEmotes)) {
                        PlayTogetherEmoteBar(model: model).padding(.bottom, 54).padding(.horizontal, 16)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let ev = model.latestEmote, ev.fromOpponent {
                        HStack(spacing: 6) {
                            Image(systemName: ev.emote.symbol)
                            Text(ev.emote.label).font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(palette.card.opacity(0.92), in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.accent))
                        .padding(.top, hud.isOn ? 18 : 58).padding(.trailing, hud.isOn ? 320 : 16)
                    }
                }
                .overlay { HUDLayer(model: model, hud: hud, chat: model.chat, settings: settings, stage: geometry.size) }
                .overlay { overlay(geometry.size) }
        }
        .clipShape(RoundedRectangle(cornerRadius: hud.isOn ? 0 : 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: hud.isOn ? 0 : 14, style: .continuous).strokeBorder(hud.isOn ? Color.clear : palette.border))
    }

    static let orbitHint = "Drag to orbit · pinch or scroll wheel to zoom"

    @ViewBuilder private func overlay(_ size: CGSize) -> some View {
        if let interruption = model.interruption {
            interrupted(interruption)
        } else if model.showsMoveEntry {
            MoveEntry(model: model)
        } else if !model.promotionChoices.isEmpty {
            PromotionPicker(model: model, side: model.game.position.sideToMove, set: settings.values.pieces)
        } else if model.lan.engine?.pendingUndo != nil, model.opponent == .lan {
            question("\(model.lan.engine?.opponentName ?? "The other player") asks to undo", "Both boards go back together.",
                     yes: "Allow Undo", no: "Decline") { model.answerUndo($0) }
        } else if model.lan.engine?.hasDrawOffer == true, model.opponent == .lan {
            question("\(model.lan.engine?.opponentName ?? "The other player") offers a draw", "Accepting ends the game.", yes: "Accept Draw", no: "Play On") { model.answerDraw($0) }
        } else if model.showsResult, let outcome = model.game.outcome {
            result(outcome)
        }
    }

    private func interrupted(_ reason: Interruption) -> some View {
        Dialog {
            Text(reason == .left ? "\(model.lanOpponent) left the match" : "\(model.lanOpponent) did not come back").font(.system(size: 18, weight: .bold)).multilineTextAlignment(.center)
            Text("The board is as it was. Choose how this game goes on.").font(.system(size: 13)).foregroundStyle(palette.secondary).multilineTextAlignment(.center)
            Button("Claim Win") { model.claimWin() }.buttonStyle(.app(.primary, wide: true)).keyboardShortcut(.defaultAction).disabled(model.game.moves.isEmpty)
            HStack(spacing: 10) {
                Button("Save & Leave") { model.leaveMatch() }.buttonStyle(.app(.plain, wide: true))
                Button("Continue vs AI") { model.continueAgainstComputer() }.buttonStyle(.app(.plain, wide: true))
            }
        }
    }

    private func question(_ title: String, _ detail: String, yes: String, no: String, answer: @escaping (Bool) -> Void) -> some View {
        Dialog {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(detail).font(.system(size: 13)).foregroundStyle(palette.secondary)
            HStack(spacing: 10) {
                Button(no) { answer(false) }.buttonStyle(.app(.plain, wide: true))
                Button(yes) { answer(true) }.buttonStyle(.app(.primary, wide: true))
            }
        }
    }

    private func result(_ outcome: GameOutcome) -> some View {
        Dialog {
            Text(outcome.winner.map { "\($0.name) wins" } ?? "Draw").font(.system(size: 24, weight: .bold))
            Text("\(outcome.reason.title) after \((model.game.moves.count + 1) / 2) moves. The game is in the archive.")
                .font(.system(size: 13)).foregroundStyle(palette.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("View Board") { model.showsResult = false }.buttonStyle(.app(.plain, wide: true))
                Button("Replay") { model.openInReplay() }.buttonStyle(.app(.plain, wide: true))
                Button("New Game") { model.showsNewGame = true }.buttonStyle(.app(.primary, wide: true))
            }
        }
    }
}

/// What the marks on the board mean.
struct Legend: View {
    var columns = false

    var body: some View {
        if columns {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 0) {
                    selected.frame(maxWidth: .infinity, alignment: .leading)
                    move.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 0) {
                    capture.frame(maxWidth: .infinity, alignment: .leading)
                    hint.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else {
            HStack(spacing: 14) {
                selected
                move
                capture
                hint
            }
        }
    }

    private var selected: some View { item("Selected", Color(hex: 0x3FE0D0), ring: true) }
    private var move: some View { item("Valid move", Color(hex: 0x3DB8FF), ring: false) }
    private var capture: some View { item("Capture", Color(hex: 0xFF5A48), ring: true) }
    private var hint: some View { item("Hint", Color(hex: 0xF0B23C), ring: true) }

    private func item(_ title: String, _ color: Color, ring: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().strokeBorder(color, lineWidth: ring ? 2.5 : 6).frame(width: 11, height: 11)
            Text(title)
        }
    }
}

/// Shown on both Macs while a lost connection may still come back.
struct ReconnectNotice: View {
    @ObservedObject var model: AppModel
    var isStacked = false
    @Environment(\.palette) private var palette

    var body: some View {
        if isStacked {
            VStack(alignment: .leading, spacing: 10) {
                wait
                HStack(spacing: 14) { actions }
            }
        } else {
            HStack(spacing: 12) {
                wait
                actions
            }
        }
    }

    @ViewBuilder private var wait: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let left = max(0, Int((model.lan.reconnectDeadline?.timeIntervalSince(time.date) ?? 0).rounded(.up)))
                Text("Connection lost. Waiting for \(model.lanOpponent) · \(left / 60):\(String(format: "%02d", left % 60))").monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(palette.text)
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Continue vs AI") { model.continueAgainstComputer() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(isStacked ? palette.link : palette.accent)
        Button("Save & Leave") { model.leaveMatch() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(palette.red)
    }
}

/// Plays a typed move, for the keyboard and for VoiceOver.
struct MoveEntry: View {
    @ObservedObject var model: AppModel
    @FocusState private var focused: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Dialog {
            Text("Enter a move").font(.system(size: 17, weight: .bold))
            TextField("Nf3, exd5, O-O or e2e4", text: $model.moveEntry)
                .textFieldStyle(.plain).font(.system(size: 18, weight: .medium, design: .monospaced)).focused($focused)
                .onSubmit { model.submitMove() }
                .padding(.horizontal, 14).frame(height: 44)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? palette.accent : palette.border))
                .accessibilityLabel("Move")
            Text(model.moveEntryError ?? "Use the move's name or its two squares.").font(.system(size: 12)).foregroundStyle(model.moveEntryError == nil ? palette.secondary : palette.red)
            HStack(spacing: 10) {
                Button("Cancel") { model.showsMoveEntry = false }.buttonStyle(.app(.plain, wide: true)).keyboardShortcut(.cancelAction)
                Button("Play Move") { model.submitMove() }.buttonStyle(.app(.primary, wide: true)).disabled(model.moveEntry.isEmpty)
            }
        }
        .onAppear { focused = true }
        .onChange(of: focused) { model.isTyping = focused }
        .onDisappear { model.isTyping = false }
    }
}

struct Dialog<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(spacing: 14) { content }
            .padding(22)
            .frame(width: 370)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.border))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}

struct CameraBar: View {
    @ObservedObject var board: BoardController
    /// Without its own plate, inside a panel.
    var isPlain = false
    @Environment(\.palette) private var palette
    private let icons: [CameraPreset: String] = [.white: "circle", .black: "circle.fill", .overhead: "square.grid.3x3", .cinematic: "film", .free: "rotate.3d"]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CameraPreset.allCases) { preset in
                Button { board.select(preset) } label: {
                    Image(systemName: icons[preset] ?? "camera")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: isPlain ? 38 : 32, height: 28)
                        .foregroundStyle(board.preset == preset ? Color.white : palette.secondary)
                        .background(board.preset == preset ? palette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(preset.title) view (\(preset.rawValue))")
                .accessibilityLabel("\(preset.title) view")
            }
        }
        .padding(isPlain ? 0 : 3)
        .background(palette.card.opacity(isPlain ? 0 : 0.90), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isPlain ? Color.clear : palette.border))
    }
}

/// Four rendered pieces over the board. The queen is chosen in advance, so Return finishes the move.
struct PromotionPicker: View {
    @ObservedObject var model: AppModel
    let side: Side
    let set: PieceSet
    @State private var choice = PieceKind.queen
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 14) {
            Text("Promote to").font(.system(size: 15, weight: .bold)).foregroundStyle(palette.gold)
            HStack(spacing: 10) {
                ForEach([PieceKind.queen, .rook, .bishop, .knight], id: \.self) { kind in
                    Button { model.choosePromotion(kind) } label: {
                        VStack(spacing: 4) {
                            PieceTile(piece: Piece(side, kind), set: set, size: 92)
                            Text(kind.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(kind == choice ? Color.white : palette.text)
                        }
                        .padding(8)
                        .background(kind == choice ? palette.accent : palette.raised, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(kind == choice ? Color.clear : palette.border))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character(kind.letter.lowercased())), modifiers: [])
                    .onHover { if $0 { choice = kind } }
                }
            }
            HStack {
                Text("Keys Q R B N · Return for \(choice.name)").font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer()
                Button("Cancel") { model.cancelPromotion() }.buttonStyle(.app).keyboardShortcut(.cancelAction)
                Button("Promote") { model.choosePromotion(choice) }.buttonStyle(.app(.primary)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .fixedSize()
        .background(palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.gold.opacity(0.7)))
        .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
    }
}

/// A rendered portrait of one piece.
struct PieceTile: View {
    let piece: Piece
    let set: PieceSet
    var size: CGFloat
    @ObservedObject private var store = RendererStore.shared

    var body: some View {
        Group {
            if let image = store.portrait(piece, set, size: size > 40 ? 360 : 96) { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() } else { Color.clear }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("\(piece.side.name) \(piece.kind.name)")
    }
}

// MARK: - Side panel

struct SidePanel: View {
    let model: AppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if settings.values.showsEvaluation {
                section(.evaluation).padding(16)
                Divider().overlay(palette.border)
            }
            section(.players).padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(palette.border)
            section(.captured).padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(palette.border)
            if settings.values.showsMoves { section(.moves) } else { Spacer(minLength: 0) }
            VStack(spacing: 12) {
                section(.callout)
                section(.buttons)
            }
            .padding(14)
        }
        .background(palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border))
    }

    private func section(_ part: GameSection.Part) -> some View { GameSection(part: part, model: model, settings: settings) }
}

/// Numbered move pairs. The list scrolls by itself; the window never does.
struct MoveList: View {
    let game: Game
    let current: Int?
    var marks: [Int: MoveMark] = [:]
    var onPick: ((Int) -> Void)?
    @Environment(\.palette) private var palette

    var body: some View {
        // A game set up with Black to move starts with an empty white column.
        let offset = game.start.sideToMove == .black ? 1 : 0
        let rows = (game.moves.count + offset + 1) / 2
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 6) {
                            Text("\(game.start.fullmoveNumber + row).").foregroundStyle(palette.muted).frame(width: 34, alignment: .leading)
                            cell(row * 2 - offset)
                            cell(row * 2 + 1 - offset)
                        }
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(row % 2 == 0 ? palette.inset : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .id(row)
                    }
                }
                .padding(.horizontal, 10)
            }
            .onAppear { scroll(proxy, offset) }
            .onChange(of: current) { scroll(proxy, offset) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, _ offset: Int) {
        if let current { proxy.scrollTo((current + offset) / 2, anchor: onPick == nil ? .bottom : .center) }
    }

    @ViewBuilder private func cell(_ index: Int) -> some View {
        if game.moves.indices.contains(index) {
            let mark = marks[index]
            let text = HStack(spacing: 3) {
                Text(game.moves[index].san)
                if let mark { Text(mark.symbol).foregroundStyle(palette.color(mark)) }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(index == current ? palette.accent.opacity(0.30) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            if let onPick {
                Button { onPick(index) } label: { text.contentShape(Rectangle()) }.buttonStyle(.plain)
            } else {
                text
            }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
        }
    }
}

extension Palette {
    func color(_ mark: MoveMark) -> Color {
        switch mark {
        case .brilliant: return gold
        case .best: return green
        case .mistake: return purple
        case .blunder: return red
        }
    }
}
