import GamboraAI
import GamboraCore
import GamboraReplay
import SwiftUI

struct ReplayView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var replay: ReplayModel
    @ObservedObject var settings: AppSettings
    /// Told when the search field takes or gives up the keyboard.
    var onTyping: (Bool) -> Void = { _ in }
    @State private var showsMoves = false
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 14) {
                BoardView(controller: replay.board, preferences: settings.values)
                    .overlay(alignment: .topLeading) {
                        Pill(text: replay.caption.map { "Move \($0)" } ?? "Start position", color: palette.cyan)
                            .background(palette.card.opacity(0.85), in: Capsule()).padding(16)
                    }
                    .overlay(alignment: .topTrailing) { CameraBar(board: replay.board).padding(16) }
                    .overlay(alignment: .bottomLeading) { if let moment = replay.moment { MomentNote(moment: moment).padding(16) } }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.border))
                transport.frame(height: 168)
            }
            GeometryReader { geometry in
                VStack(spacing: 14) {
                    if replay.collection == .classics {
                        ClassicLibrary(replay: replay, onTyping: onTyping)
                        ClassicStory(replay: replay, showsMoves: $showsMoves).frame(height: min(430, (geometry.size.height - 14) * 0.575))
                    } else if replay.collection == .familyAlbum {
                        ShelfPicker(replay: replay)
                        FamilyAlbumView(replay: replay)
                    } else {
                        archive
                        if let current = replay.current, let analysis = current.analysis, let game = try? current.game(), model.assistancePolicy.allowsAlternateAnalysis {
                            ReviewGraphView(
                                game: game,
                                analysis: analysis,
                                currentPly: replay.timeline.ply,
                                title: current.title,
                                onJump: { replay.jump(to: $0) },
                                onRetry: { ply in
                                    replay.jump(to: ply)
                                    model.profiles.unlock(.secondLook, for: model.activeProfile.id)
                                    replay.branch()
                                },
                                onSavePuzzle: { tp in model.saveTurningPointAsPuzzle(tp, from: game, title: current.title) }
                            )
                        }
                        moves.frame(height: 210)
                    }
                }
            }
            .frame(width: 330)
        }
        .padding(14)
        .onDisappear { onTyping(false) }
    }

    // MARK: Timeline

    private var transport: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Eyebrow("Move timeline")
                    Spacer()
                    if let message = replay.message {
                        Text(message).font(.system(size: 12)).foregroundStyle(palette.red).lineLimit(1)
                    } else if let note = replay.note {
                        Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.gold).lineLimit(1)
                    } else {
                        Text(replay.classic == nil ? "Compact PGN + JSON · not a video file" : "Built-in classic · read-only").font(.system(size: 12)).foregroundStyle(palette.muted)
                    }
                }
                TimelineSlider(replay: replay).frame(height: 46)
                HStack(spacing: 8) {
                    step("backward.end.fill", "First position") { replay.jump(to: 0) }
                    step("backward.frame.fill", "Previous move") { replay.stepBack() }
                    Button { replay.togglePlay() } label: {
                        Label(replay.timeline.isPlaying ? "Pause" : "Play", systemImage: replay.timeline.isPlaying ? "pause.fill" : "play.fill").frame(width: 72)
                    }
                    .buttonStyle(.app(.primary)).disabled(replay.timeline.count == 0)
                    step("forward.frame.fill", "Next move") { replay.stepForward() }
                    step("forward.end.fill", "Last position") { replay.jump(to: replay.timeline.count) }
                    Choices(values: ReplayTimeline.speeds.map { ($0, $0 == 0.5 ? "0.5×" : "\(Int($0))×") },
                            selection: Binding(get: { replay.timeline.speed }, set: { replay.setSpeed($0) }), label: "Playback speed")
                        .padding(.leading, 6)
                    Spacer(minLength: 8)
                    Button("Branch & Play From Here") { replay.branch() }.buttonStyle(.app(.primary)).disabled(replay.timeline.count == 0)
                }
                HStack(spacing: 16) {
                    ForEach(MoveMark.allCases, id: \.self) { mark in
                        HStack(spacing: 6) {
                            Capsule().fill(palette.color(mark)).frame(width: 4, height: 12)
                            Text("\(mark.rawValue == "best" ? "Best move" : mark.rawValue.capitalized)").font(.system(size: 11)).foregroundStyle(palette.secondary)
                        }
                    }
                    if replay.classic != nil {
                        HStack(spacing: 6) {
                            Diamond().fill(palette.gold).frame(width: 8, height: 8)
                            Text("Turning point").font(.system(size: 11)).foregroundStyle(palette.secondary)
                        }
                    }
                    Spacer()
                    if replay.current != nil, replay.current?.analysis == nil {
                        Button(replay.isAnalysing ? "Analysing…" : "Find brilliant moves and blunders") { replay.analyse() }
                            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.accent).disabled(replay.isAnalysing)
                    }
                }
            }
        }
    }

    private func step(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 12) }.buttonStyle(.app).accessibilityLabel(label).help(label)
    }

    // MARK: Archive

    private var archive: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 10) {
                ShelfPicker(replay: replay).padding([.horizontal, .top], 14)
                HStack {
                    Text("Game Archive").font(.system(size: 18, weight: .bold))
                    Spacer()
                    Button("Import PGN") { replay.importPGN() }.buttonStyle(.app)
                }
                .padding(.horizontal, 16)
                if replay.games.isEmpty {
                    Text("No saved games. Finished games are added here, and you can import a PGN file.").font(.system(size: 13)).foregroundStyle(palette.secondary).padding(.horizontal, 16)
                    Spacer()
                } else {
                    // Only whole cards are shown: the list is as tall as the rows that fit, and scrolling stops on a row.
                    GeometryReader { geometry in
                        let space = geometry.size.height - 12, rows = max(1, Int((space + 8) / (Self.rowHeight + 8)))
                        let height = min((space + 8) / CGFloat(rows) - 8, Self.rowHeight * 1.25)
                        ScrollView {
                            LazyVStack(spacing: 8) { ForEach(replay.games) { row($0).frame(height: height) } }.scrollTargetLayout().padding(.horizontal, 12)
                        }
                        .scrollTargetBehavior(.viewAligned)
                        .frame(height: CGFloat(rows) * (height + 8) - 8)
                    }
                }
            }
        }
    }

    private static let rowHeight: CGFloat = 78

    private func row(_ game: ArchivedGame) -> some View {
        let chosen = game.id == replay.current?.id
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(game.date.formatted(.dateTime.month(.abbreviated).day())).font(.system(size: 11)).foregroundStyle(palette.muted)
                Text(game.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(game.opening).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 4) {
                Text(String(format: "%.1f KB", Double(game.byteCount) / 1024)).font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.muted)
                Text(game.result.replacingOccurrences(of: "1/2", with: "½").replacingOccurrences(of: "-", with: "–")).font(.system(size: 13, weight: .bold))
                    .foregroundStyle(game.result == "1-0" ? palette.green : game.result == "0-1" ? palette.red : palette.gold)
                Button("Export PGN") { replay.export(game) }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.accent)
            }
        }
        .padding(.horizontal, 11)
        .frame(maxHeight: .infinity)
        .background(chosen ? palette.accentSoft : palette.inset, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? palette.accent : palette.border))
        .contentShape(Rectangle())
        .onTapGesture { replay.open(game.id) }
        .contextMenu {
            Button("Export PGN…") { replay.export(game) }
            Button("Delete Game", role: .destructive) { replay.delete(game.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { replay.open(game.id) }
    }

    private var moves: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Eyebrow("Moves").padding(.horizontal, 16).padding(.top, 14)
                MoveList(game: replay.timeline.game, current: replay.timeline.currentMoveIndex, marks: replay.marks) { replay.jump(to: $0 + 1) }.padding(.bottom, 8)
            }
        }
    }
}

/// The move slider with its marks. Dragging moves the pieces continuously and rests on the nearest move.
struct TimelineSlider: View {
    @ObservedObject var replay: ReplayModel
    @Environment(\.palette) private var palette

    var body: some View {
        let timeline = replay.timeline, count = max(1, timeline.count)
        HStack(spacing: 12) {
            Text("Start").font(.system(size: 12)).foregroundStyle(palette.muted)
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 18), middle = geometry.size.height * 0.64
                let x = 9 + width * timeline.value / Double(count)
                ZStack {
                    Capsule().fill(palette.isDark ? palette.raised : palette.border).frame(width: geometry.size.width, height: 6).position(x: geometry.size.width / 2, y: middle)
                    Capsule().fill(palette.accent).frame(width: max(6, x), height: 6).position(x: max(6, x) / 2, y: middle)
                    ForEach(replay.marks.keys.sorted(), id: \.self) { index in
                        Capsule().fill(palette.color(replay.marks[index]!)).frame(width: 4, height: 18).position(x: 9 + width * Double(index + 1) / Double(count), y: middle)
                    }
                    ForEach(replay.classic?.moments ?? []) { moment in
                        Diamond().fill(palette.gold).frame(width: 8, height: 8).position(x: 9 + width * Double(moment.ply) / Double(count), y: middle + 13)
                    }
                    Circle().fill(.white).overlay(Circle().strokeBorder(palette.accent, lineWidth: 3)).frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1).position(x: x, y: middle)
                    Text(moveNumber).font(.system(size: 11, weight: .bold)).monospacedDigit().position(x: min(max(x, 14), geometry.size.width - 14), y: middle - 20)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { replay.scrub(to: ($0.location.x - 9) / width * Double(count)) }.onEnded { _ in replay.settle() })
            }
            Text("Move \((timeline.count + 1) / 2)").font(.system(size: 12)).foregroundStyle(palette.muted).monospacedDigit()
        }
        .accessibilityElement()
        .accessibilityLabel("Move slider")
        .accessibilityValue(replay.caption ?? "Start position")
        .accessibilityAdjustableAction { $0 == .increment ? replay.jump(to: timeline.ply + 1) : replay.stepBack() }
    }

    private var moveNumber: String {
        guard let index = replay.timeline.currentMoveIndex else { return "0" }
        return String(replay.timeline.game.positions[index].fullmoveNumber)
    }
}
