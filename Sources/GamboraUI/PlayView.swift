import GamboraAI
import GamboraCore
import GamboraRenderer
import SwiftUI

struct PlayView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var board: BoardController
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 14) {
            stage
            if settings.values.showsHUD { SidePanel(model: model, settings: settings).frame(width: 330) }
        }
        .padding(14)
    }

    private var stage: some View {
        GeometryReader { geometry in
            BoardView(controller: board, preferences: settings.values)
                .overlay(alignment: .topLeading) { Pill(text: board.preset.caption, color: palette.cyan).background(palette.card.opacity(0.85), in: Capsule()).padding(16) }
                .overlay(alignment: .topTrailing) { CameraBar(board: board).padding(16) }
                .overlay(alignment: .bottomLeading) {
                    if geometry.size.width > 760 {
                        Floating { Text("Drag to orbit · pinch or scroll wheel to zoom").foregroundStyle(palette.secondary) }.padding(16)
                    }
                }
                .overlay(alignment: .bottomTrailing) { legend.padding(16) }
                .overlay(alignment: .top) { if model.opponent == .lan, !model.game.isOver, model.lan.state == .reconnecting { reconnecting.padding(.top, 62) } }
                .overlay { overlay(geometry.size) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border))
    }

    private var legend: some View {
        Floating {
            HStack(spacing: 14) {
                item("Selected", Color(hex: 0x3FE0D0), ring: true)
                item("Valid move", Color(hex: 0x3DB8FF), ring: false)
                item("Capture", Color(hex: 0xFF5A48), ring: true)
                item("Hint", Color(hex: 0xF0B23C), ring: true)
            }
            .foregroundStyle(palette.text)
        }
    }

    private func item(_ title: String, _ color: Color, ring: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().strokeBorder(color, lineWidth: ring ? 2.5 : 6).frame(width: 11, height: 11)
            Text(title)
        }
    }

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

    /// Shown on both Macs while a lost connection may still come back.
    private var reconnecting: some View {
        Floating {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let left = max(0, Int((model.lan.reconnectDeadline?.timeIntervalSince(time.date) ?? 0).rounded(.up)))
                    Text("Connection lost. Waiting for \(model.lanOpponent) · \(left / 60):\(String(format: "%02d", left % 60))").monospacedDigit()
                }
                .foregroundStyle(palette.text)
                Button("Continue vs AI") { model.continueAgainstComputer() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(palette.accent)
                Button("Save & Leave") { model.leaveMatch() }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(palette.red)
            }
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
    @Environment(\.palette) private var palette
    private let icons: [CameraPreset: String] = [.white: "circle", .black: "circle.fill", .overhead: "square.grid.3x3", .cinematic: "film", .free: "rotate.3d"]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CameraPreset.allCases) { preset in
                Button { board.select(preset) } label: {
                    Image(systemName: icons[preset] ?? "camera")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 28)
                        .foregroundStyle(board.preset == preset ? Color.white : palette.secondary)
                        .background(board.preset == preset ? palette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(preset.title) view (\(preset.rawValue))")
                .accessibilityLabel("\(preset.title) view")
            }
        }
        .padding(3)
        .background(palette.card.opacity(0.90), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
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
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if settings.values.showsEvaluation {
                evaluation.padding(16)
                Divider().overlay(palette.border)
            }
            players.padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(palette.border)
            captured.padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(palette.border)
            if settings.values.showsMoves { moves } else { Spacer(minLength: 0) }
            VStack(spacing: 12) {
                callout
                buttons
            }
            .padding(14)
        }
        .background(palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border))
    }

    private var evaluation: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("Evaluation")
                Spacer()
                Text(model.evaluationText).font(.system(size: 22, weight: .bold)).monospacedDigit()
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x1A2231))
                    Capsule().fill(Color(hex: 0xF4F1E8)).frame(width: max(10, geometry.size.width * model.evaluationShare))
                }
                .overlay(Capsule().strokeBorder(palette.border))
            }
            .frame(height: 12)
            .accessibilityElement()
            .accessibilityLabel("Evaluation \(model.evaluationText), \(model.evaluationSummary)")
            Text(model.evaluationSummary).font(.system(size: 12)).foregroundStyle(palette.secondary)
        }
    }

    private var players: some View {
        VStack(spacing: 9) {
            ForEach([Side.white, .black], id: \.self) { who in
                HStack(spacing: 9) {
                    Circle().fill(who == .white ? Color(hex: 0xF4F1E8) : Color(hex: 0x15171C))
                        .overlay(Circle().strokeBorder(who == .white ? palette.border : palette.gold, lineWidth: 1.5)).frame(width: 14, height: 14)
                    Text(model.name(of: who)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if model.isThinking, model.game.position.sideToMove == who {
                        Text("Thinking").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    if let clocks = model.clocks {
                        let left = who == .white ? clocks.white : clocks.black
                        let running = model.game.position.sideToMove == who && !model.game.isOver
                        Text(time(left)).font(.system(size: 14, weight: running ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(left < 30 ? palette.red : running ? palette.text : palette.muted)
                    }
                }
            }
        }
    }

    private func time(_ seconds: Double) -> String {
        if seconds < 20 { return String(format: "0:%04.1f", seconds) }
        let whole = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    private var captured: some View {
        let white = model.game.captured(by: .white), black = model.game.captured(by: .black)
        // Counted on the board, so promotions and set-up positions are right.
        let lead = PieceKind.allCases.reduce(0) { sum, kind in
            let position = model.game.position
            return sum + kind.points * (position.bitboard(.white, kind).nonzeroBitCount - position.bitboard(.black, kind).nonzeroBitCount)
        }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Eyebrow("Captured")
                Spacer()
                Text(lead == 0 ? "Material even" : "\(lead > 0 ? "White" : "Black") +\(abs(lead))").font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
            row("White took", white, .black)
            row("Black took", black, .white)
        }
    }

    private func row(_ title: String, _ kinds: [PieceKind], _ side: Side) -> some View {
        HStack(spacing: 0) {
            Text(title).font(.system(size: 12)).foregroundStyle(palette.muted).frame(width: 78, alignment: .leading)
            HStack(spacing: kinds.count > 8 ? -11 : -7) {
                ForEach(Array(kinds.enumerated()), id: \.offset) { _, kind in
                    PieceTile(piece: Piece(side, kind), set: settings.values.pieces, size: 26)
                }
            }
            // Black pieces need a lighter plate to show against the dark card.
            .background { if palette.isDark, side == .black, !kinds.isEmpty { Capsule().fill(Color(hex: 0x6F7F9B)).padding(.horizontal, -3) } }
            if kinds.isEmpty { Text("None").font(.system(size: 12)).foregroundStyle(palette.muted) }
            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    private var moves: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow("Moves").padding(.horizontal, 16).padding(.top, 12)
            if model.game.moves.isEmpty {
                Text(model.isPlayersTurn ? "Select a piece to see where it can go." : "Waiting for the first move.")
                    .font(.system(size: 12)).foregroundStyle(palette.muted).padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else {
                MoveList(game: model.game, current: model.game.moves.count - 1)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var callout: some View {
        if let hint = model.hint {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(hint.headline).font(.system(size: 14, weight: .bold)).foregroundStyle(palette.gold).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    if hint.swing >= 30, hint.motif != .mate {
                        Text(String(format: "%+.1f", Double(hint.swing) / 100)).font(.system(size: 14, weight: .bold)).foregroundStyle(palette.green)
                    }
                }
                Text(hint.detail).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.gold.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.gold.opacity(0.55)))
        } else if let notice = model.notice {
            note(notice, nil)
        } else if let square = model.selection, let piece = model.game.position.piece(at: square) {
            let targets = model.game.position.legalMoves(from: square)
            let captures = targets.filter(\.isCapture)
            let quiet = Set(targets.map(\.to)).count - Set(captures.map(\.to)).count
            note("\(piece.kind.name) \(Squares.name(square)) selected",
                 targets.isEmpty ? "No legal moves" : "\(quiet) quiet \(quiet == 1 ? "move" : "moves")"
                    + (captures.isEmpty ? "" : " · \(Set(captures.map(\.to)).count) \(Set(captures.map(\.to)).count == 1 ? "capture" : "captures") on \(Set(captures.map { Squares.name($0.to) }).sorted().joined(separator: ", "))"))
        }
    }

    private func note(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(palette.secondary) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.accent.opacity(0.5)))
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Undo") { model.undo() }.buttonStyle(.app(.plain, wide: true)).disabled(!model.canUndo)
            Button(model.isFindingHint ? "Finding…" : model.hint == nil ? "Hint" : "Hide Hint") { model.requestHint() }
                .buttonStyle(.app(.primary, wide: true)).disabled(!model.canHint)
            Button("New Game") { model.showsNewGame = true }.buttonStyle(.app(.plain, wide: true))
        }
    }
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
