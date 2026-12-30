import GamboraAI
import GamboraCore
import GamboraReplay
import SwiftUI

/// Clickable post-game evaluation graph, per-player mark counts, and turning points for Replay Studio (G3).
struct ReviewGraphView: View {
    let game: Game
    let analysis: GameAnalysis
    let currentPly: Int
    let title: String
    var onJump: (Int) -> Void
    var onRetry: (Int) -> Void
    var onSavePuzzle: (ReviewTurningPoint) -> Void
    @Environment(\.palette) private var palette

    private var summary: ReviewSummary { analysis.summary(for: game) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Eyebrow("Post-game review")
                Spacer()
                Text("Click graph to jump").font(.system(size: 10.5)).foregroundStyle(palette.muted)
            }

            // Evaluation graph
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = max(1, geo.size.height)
                let scores = analysis.scores
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(palette.inset)
                    // Zero line
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: h / 2))
                        p.addLine(to: CGPoint(x: w, y: h / 2))
                    }
                    .stroke(palette.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    if scores.count > 1 {
                        // Filled white advantage area
                        Path { p in
                            for (i, raw) in scores.enumerated() {
                                let x = w * CGFloat(i) / CGFloat(scores.count - 1)
                                let clamped = max(-800, min(800, raw))
                                let y = h * (0.5 - CGFloat(clamped) / 1600.0)
                                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(palette.accent, lineWidth: 2)

                        // Current ply cursor
                        let clampedPly = min(max(currentPly, 0), scores.count - 1)
                        let cx = w * CGFloat(clampedPly) / CGFloat(scores.count - 1)
                        Path { p in
                            p.move(to: CGPoint(x: cx, y: 2))
                            p.addLine(to: CGPoint(x: cx, y: h - 2))
                        }
                        .stroke(palette.gold, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard scores.count > 1 else { return }
                    let frac = min(max(drag.location.x / w, 0), 1)
                    let ply = Int((frac * CGFloat(scores.count - 1)).rounded())
                    onJump(ply)
                })
            }
            .frame(height: 68)
            .accessibilityLabel("Evaluation graph")

            // Per-player counts
            HStack(spacing: 12) {
                countsRow("White", summary.whiteCounts)
                Spacer()
                countsRow("Black", summary.blackCounts)
            }

            // Up to 3 turning points
            if !summary.turningPoints.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(summary.turningPoints) { tp in
                        HStack(spacing: 8) {
                            Button { onJump(tp.ply) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("\(tp.moveNumber)\(tp.side == .white ? "." : "…") \(tp.playedSAN) \(tp.mark.symbol)")
                                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(tp.mark == .brilliant ? palette.green : palette.red)
                                        if let best = tp.bestSAN, best != tp.playedSAN {
                                            Text("Best: \(best)").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary)
                                        }
                                    }
                                    Text(tp.summary).font(.system(size: 10.5)).foregroundStyle(palette.muted).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button("Retry") { onRetry(tp.ply - 1) }
                                .buttonStyle(.app)
                                .controlSize(.small)
                            Button("Puzzle") { onSavePuzzle(tp) }
                                .buttonStyle(.app)
                                .controlSize(.small)
                        }
                        .padding(8)
                        .background(palette.inset, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(12)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border))
    }

    private func countsRow(_ label: String, _ counts: [MoveMark: Int]) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.secondary)
            Text("!! \(counts[.brilliant, default: 0])").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(palette.green)
            Text("? \(counts[.mistake, default: 0])").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(palette.gold)
            Text("?? \(counts[.blunder, default: 0])").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(palette.red)
        }
    }
}
