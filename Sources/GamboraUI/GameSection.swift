import GamboraAI
import GamboraCore
import GamboraRenderer
import SwiftUI

/// One part of the game information. The side panel stacks all of them, and in HUD mode each has its own floating panel.
struct GameSection: View {
    enum Part { case evaluation, players, captured, moves, callout, buttons }

    let part: Part
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    /// The title bar of the panel takes the place of the heading.
    var inHUD = false
    @Environment(\.palette) private var palette

    var body: some View {
        switch part {
        case .evaluation: evaluation
        case .players: players
        case .captured: captured
        case .moves: moves
        case .callout: callout
        case .buttons: buttons
        }
    }

    private var evaluation: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow(inHUD ? (model.game.isOver ? "Game over" : "\(model.game.position.sideToMove.name) to move") : "Evaluation")
                Spacer()
                if model.isEvaluationLocked {
                    Label("Locked", systemImage: "lock.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.secondary).frame(height: 26)
                } else { Text(model.evaluationText).font(.system(size: 22, weight: .bold)).monospacedDigit() }
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x1A2231))
                    if !model.isEvaluationLocked { Capsule().fill(Color(hex: 0xF4F1E8)).frame(width: max(10, geometry.size.width * model.evaluationShare)) }
                }
                .opacity(model.isEvaluationLocked ? 0.35 : 1)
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
                        Text(GameSection.time(left)).font(.system(size: 14, weight: running ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(left < 30 ? palette.red : running ? palette.text : palette.muted)
                    }
                }
            }
        }
    }

    static func time(_ seconds: Double) -> String {
        if seconds < 20 { return String(format: "0:%04.1f", seconds) }
        let whole = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    private var captured: some View {
        let white = model.game.captured(by: .white), black = model.game.captured(by: .black)
        let lead = model.materialLead
        let material = Text(lead == 0 ? "Material even" : "\(lead > 0 ? "White" : "Black") +\(abs(lead))").font(.system(size: 12)).foregroundStyle(palette.secondary)
        return VStack(alignment: .leading, spacing: 7) {
            if !inHUD {
                HStack {
                    Eyebrow("Captured")
                    Spacer()
                    material
                }
            }
            row("White took", white, .black)
            row("Black took", black, .white)
            if inHUD { material }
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
            if !inHUD { Eyebrow("Moves").padding(.horizontal, 16).padding(.top, 12) }
            if model.game.moves.isEmpty {
                Text(model.isPlayersTurn ? "Select a piece to see where it can go." : "Waiting for the first move.")
                    .font(.system(size: 12)).foregroundStyle(palette.muted).padding(.horizontal, inHUD ? 12 : 16)
                Spacer(minLength: 0)
            } else {
                MoveList(game: model.game, current: model.game.moves.count - 1)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var callout: some View {
        if model.heldMove != nil || (model.lastCoachVerdict != nil && model.activeCoachMode != .off) || model.activeHintLadder != nil {
            CoachView(model: model)
        } else if let hint = model.hint {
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
        } else if inHUD {
            // Something always stands here, so the panel keeps its size while pieces are picked.
            note(model.status, model.isThinking ? "The computer is thinking" : model.isPlayersTurn ? "Pick a piece to see its moves" : "Waiting for the other side")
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
            Button { model.undo() } label: { LockLabel(title: "Undo", isLocked: model.isUndoLocked) }.buttonStyle(.app(.plain, wide: true)).disabled(!model.canUndo)
                .help(model.isUndoLocked ? "The rules of this match allow no takebacks" : "Take back the last move")
            Button { model.requestHint() } label: { LockLabel(title: model.isFindingHint ? "Finding…" : model.hint == nil ? "Hint" : "Hide Hint", isLocked: model.isHintLocked) }
                .buttonStyle(.app(model.isHintLocked ? .plain : .primary, wide: true)).disabled(!model.canHint)
                .help(model.isHintLocked ? "The rules of this match allow no hints" : "Show a good move and the reason for it")
            Button("New Game") { model.showsNewGame = true }.buttonStyle(.app(.plain, wide: true))
        }
    }
}

/// A button title that shows a lock while the rules of a match forbid the action.
struct LockLabel: View {
    let title: String
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 5) {
            if isLocked { Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold)) }
            Text(title)
        }
        .accessibilityElement()
        .accessibilityLabel(isLocked ? "\(title), locked by the match rules" : title)
    }
}
