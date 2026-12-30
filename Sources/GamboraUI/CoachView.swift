import GamboraAI
import GamboraCore
import SwiftUI

/// Coach feedback card, shown inside the existing Hint HUD panel (HUD mode) or Play sidebar (Classic Docked).
struct CoachView: View {
    @ObservedObject var model: AppModel
    @Environment(\.palette) private var palette

    var body: some View {
        if !model.assistancePolicy.allowsCoach {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(palette.gold)
                Text("Coach is locked by LAN match rules.").font(.system(size: 12)).foregroundStyle(palette.muted)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))
        } else if let held = model.heldMove {
            heldCard(held.verdict)
        } else if let verdict = model.lastCoachVerdict, model.activeCoachMode != .off {
            quietCard(verdict)
        } else if let ladder = model.activeHintLadder {
            ladderCard(ladder)
        } else {
            EmptyView()
        }
    }

    private func heldCard(_ verdict: CoachVerdict) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Pill(text: "\(verdict.quality.symbol) Blunder warning", color: palette.red)
                Spacer()
                if model.assistancePolicy.allowsCoachScores {
                    Text(String(format: "−%.1f", Double(verdict.centipawnLoss) / 100.0))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.red)
                }
            }
            Text(verdict.headline).font(.system(size: 14, weight: .bold))
            Text(verdict.explanation).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 3) {
                Eyebrow("Engine best line")
                Text(verdict.suggestionTitle).font(.system(size: 12, weight: .semibold))
                Text(verdict.suggestionDetail).font(.system(size: 11)).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))

            Button("Try another move") { model.tryAnotherMove() }
                .buttonStyle(.app(.primary, wide: true))
            HStack(spacing: 8) {
                Button("Show me why") { model.showHeldMoveWhy() }
                    .buttonStyle(.app(.plain, wide: true))
                Button("Play \(verdict.san) anyway") { model.playHeldMoveAnyway() }
                    .buttonStyle(.app(.plain, wide: true))
            }
            Text("Preview held before commit — no move has been played yet.")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.muted)
        }
        .padding(12)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(palette.red.opacity(0.55)))
    }

    private func quietCard(_ verdict: CoachVerdict) -> some View {
        let tone: Color = {
            switch verdict.quality {
            case .brilliant, .good: return palette.green
            case .inaccuracy: return palette.gold
            case .mistake, .blunder: return palette.red
            }
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Pill(text: "\(verdict.quality.symbol) \(verdict.quality.label)", color: tone)
                Spacer()
                Text(verdict.san).font(.system(size: 12, weight: .bold, design: .monospaced))
            }
            Text(verdict.headline).font(.system(size: 12.5, weight: .semibold))
            Text(verdict.explanation).font(.system(size: 11.5)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(tone.opacity(0.4)))
    }

    private func ladderCard(_ ladder: HintLadder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Eyebrow("Hint ladder · Step \(model.hintLadderStep)/3")
                Spacer()
                Button("Clear") { model.clearHintLadder() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.link)
            }
            Text(ladder.step1Question).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            if model.hintLadderStep >= 2 {
                Text(ladder.step2Prompt).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.gold)
            }
            if model.hintLadderStep >= 3 {
                Text(ladder.step3Reason).font(.system(size: 11.5)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.hintLadderStep < 3 {
                Button("Next hint") { model.advanceHintLadder() }
                    .buttonStyle(.app(.primary, wide: true))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.border))
    }
}
