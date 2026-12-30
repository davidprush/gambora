import GamboraAI
import GamboraCore
import GamboraReplay
import SwiftUI

struct AIView: View {
    enum SparringControl: Equatable {
        case modeSwitch, level, pace, fallbackNotice, adaptiveSuggestion
    }

    static func sparringControls(config: SparringConfig, profile: PlayerProfile,
                                 available: Bool = SparringFeature.isAvailable) -> [SparringControl] {
        guard available else { return [] }
        var controls: [SparringControl] = [.modeSwitch]
        if SparringFeature.isEnabled(config, available: available) {
            controls += [.level, .pace, .fallbackNotice]
            if profile.suggestionForSparring(featureAvailable: available) != nil {
                controls.append(.adaptiveSuggestion)
            }
        }
        return controls
    }

    var visibleSparringControls: [SparringControl] {
        Self.sparringControls(config: settings.values.sparring, profile: model.activeProfile)
    }

    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 14) {
            difficulty
            VStack(spacing: 14) {
                engine
                hint.frame(height: 214)
            }
        }
        .padding(14)
    }

    private var difficulty: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow("AI difficulty")
                        Text("Choose your opponent").font(.system(size: 20, weight: .bold))
                    }
                    Spacer()
                    if visibleSparringControls.contains(.modeSwitch) {
                        Choices(values: [(false, "Classic"), (true, "Sparring")], selection: $settings.values.sparring.isEnabled, label: "Opponent mode")
                    }
                }
                if visibleSparringControls.contains(.level) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(settings.values.sparring.label).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Pill(text: model.sparringOpponent.status.shortLabel, color: palette.cyan)
                        }
                        Choices(values: SparringConfig.levels.map { ($0, "\($0)") }, selection: $settings.values.sparring.level, label: "Sparring level")
                        Toggle("Natural thinking pace (0.5–1.5 s)", isOn: $settings.values.sparring.naturalPace).toggleStyle(SwitchStyle())
                        Text(model.sparringOpponent.status.detail).font(.system(size: 11)).foregroundStyle(palette.muted)
                        if let suggestion = model.activeProfile.adaptiveSuggestion {
                            HStack {
                                Text(suggestion.reason).font(.system(size: 11)).foregroundStyle(palette.secondary)
                                Spacer()
                                Button("Try ≈\(suggestion.suggestedLevel)") { model.acceptAdaptiveSuggestion() }.buttonStyle(.app(.primary))
                            }
                            .padding(8)
                            .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(10)
                    .background(palette.inset, in: RoundedRectangle(cornerRadius: 10))
                }
                VStack(spacing: 9) { ForEach(AITier.allCases) { row($0) } }
                Text("Ratings are design targets, not measured results.").font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer(minLength: 4)
                HStack {
                    Text("Thinking time").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(String(format: "up to %.1f s / move", settings.values.thinkingTime)).font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(palette.secondary)
                }
                Track(value: $settings.values.thinkingTime, range: 0.5...10, step: 0.5, label: "Thinking time in seconds")
                Text("Used in full by Master and Apex. Low clocks shorten it. The other levels search a fixed depth.").font(.system(size: 12)).foregroundStyle(palette.muted)
                HStack(spacing: 12) {
                    Text("Personality").font(.system(size: 13, weight: .semibold))
                    Choices(values: Personality.allCases.map { ($0, $0.title) }, selection: $settings.values.personality, label: "Personality")
                }
                .padding(.top, 4)
                Text(settings.values.personality.detail + ".").font(.system(size: 12)).foregroundStyle(palette.muted)
                Spacer(minLength: 4)
                Button("Play \(settings.values.tier.title)") {
                    model.request(opponent: .computer, side: model.side, minutes: settings.values.clockMinutes)
                }
                .buttonStyle(.app(.primary, wide: true))
            }
        }
    }

    private func row(_ tier: AITier) -> some View {
        let chosen = settings.values.tier == tier
        return Button { settings.values.tier = tier } label: {
            HStack(spacing: 13) {
                Circle().strokeBorder(chosen ? palette.accent : palette.muted, lineWidth: chosen ? 5 : 1.5).frame(width: 17, height: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tier.title).font(.system(size: 15, weight: .semibold))
                    Text(tier.method).font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                Spacer()
                Pill(text: tier.badge(usesGPU: model.evaluatorUsesGPU), color: palette.accent, filled: chosen)
                Text("~\(String(tier.targetElo))").font(.system(size: 13, weight: .medium, design: .monospaced)).foregroundStyle(palette.secondary).frame(width: 52, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(chosen ? palette.accentSoft : palette.inset, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? palette.accent : palette.border, lineWidth: chosen ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var engine: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("Engine")
                Text("Swift rules core, PeSTO evaluation").font(.system(size: 20, weight: .bold))
                Spacer(minLength: 0)
                box("64-bit magic bitboards", "Move generation, make and unmake, Zobrist hashing. Shared by search, hints, LAN sync and replay.", palette.cyan)
                arrow
                box("Full FIDE rules", "Castling, en passant and promotion. Checkmate and stalemate. Draws by repetition, 50 moves and material.", palette.gold)
                arrow
                HStack(spacing: 12) {
                    box("PeSTO on the CPU", "Fixed tables of piece and square values. Every level judges positions with them.", palette.green, active: true)
                    box("MLX on the GPU", "Optional. The same tables, scored in one batch to set Apex's move order.", palette.purple, active: model.evaluatorUsesGPU)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("Apex's moves are ordered by: \(model.evaluatorUsesGPU ? "MLX GPU" : "CPU Evaluator"). No neural network, no language model and no download.").font(.system(size: 12)).foregroundStyle(palette.secondary)
            }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.down").font(.system(size: 12, weight: .bold)).foregroundStyle(palette.muted).frame(maxWidth: .infinity)
    }

    private func box(_ title: String, _ detail: String, _ color: Color, active: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if active { Pill(text: "Active", color: color) }
            }
            Text(detail).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.65)))
    }

    private var hint: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                Eyebrow("Tactical hint")
                if let hint = model.hint {
                    Text(hint.headline).font(.system(size: 19, weight: .bold)).foregroundStyle(palette.gold).lineLimit(1).minimumScaleFactor(0.7)
                    if hint.swing >= 30, hint.motif != .mate {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(format: "%+.1f", Double(hint.swing) / 100)).font(.system(size: 20, weight: .bold)).foregroundStyle(palette.green)
                            Text("evaluation swing").font(.system(size: 13)).foregroundStyle(palette.secondary)
                        }
                    }
                    Text(hint.detail).font(.system(size: 13)).foregroundStyle(palette.secondary).lineLimit(3)
                } else if model.isHintLocked {
                    Label("Hints are locked", systemImage: "lock.fill").font(.system(size: 17, weight: .bold))
                    Text("The rules of this match allow no hints. They work again when the game is over.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Get a move and the reason for it").font(.system(size: 17, weight: .bold))
                    Text("Hints name the idea, such as a fork, a pin or a free piece, and draw a dashed arc on the board.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Button(model.isFindingHint ? "Finding…" : model.hint == nil ? "Find a Hint" : "Hide Hint") { model.requestHint() }.buttonStyle(.app(.plain, wide: true)).disabled(!model.canHint)
                    Button("Show Board") { model.tab = .play }.buttonStyle(.app(.plain, wide: true))
                }
            }
        }
    }
}
