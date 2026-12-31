import GamboraReplay
import SwiftUI

/// Chooses between the built-in classics and the player's own games.
struct ShelfPicker: View {
    @ObservedObject var replay: ReplayModel

    var body: some View {
        Choices(values: [(ReplayCollection.classics, "Classics (\(replay.classics.count))"), (.mine, "My Games (\(replay.games.count))"), (.familyAlbum, "Family (\(replay.familyGames.count))")],
                selection: Binding(get: { replay.collection }, set: { replay.show($0) }), label: "Collection")
    }
}

/// The list of classics with search and filter.
struct ClassicLibrary: View {
    @ObservedObject var replay: ReplayModel
    var onTyping: (Bool) -> Void
    @FocusState private var isSearching: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 10) {
                ShelfPicker(replay: replay).padding([.horizontal, .top], 14)
                HStack(spacing: 8) {
                    searchField
                    filter
                }
                .padding(.horizontal, 12)
                let shown = replay.shownClassics
                if shown.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("No classic matches.").font(.system(size: 13)).foregroundStyle(palette.secondary)
                        Button("Show All") {
                            replay.search = ""
                            replay.era = nil
                            replay.theme = nil
                        }
                        .buttonStyle(.app)
                    }
                    .padding(.horizontal, 16)
                    Spacer()
                } else {
                    // Only whole rows are shown, as in the archive.
                    GeometryReader { geometry in
                        let space = geometry.size.height - 12, rows = max(1, Int((space + 6) / (Self.rowHeight + 6)))
                        let height = (space + 6) / CGFloat(rows) - 6
                        ScrollViewReader { reader in
                            ScrollView {
                                LazyVStack(spacing: 6) { ForEach(shown) { row($0).frame(height: height) } }.scrollTargetLayout().padding(.horizontal, 12)
                            }
                            .scrollTargetBehavior(.viewAligned)
                            // The open game is in sight when the studio comes back.
                            .onAppear { if let id = replay.classic?.id { reader.scrollTo(id, anchor: .top) } }
                        }
                        .frame(height: CGFloat(rows) * (height + 6) - 6)
                    }
                }
            }
        }
    }

    private static let rowHeight: CGFloat = 54

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(palette.muted)
            TextField("Player, year, opening", text: $replay.search)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearching)
                .onChange(of: isSearching) { onTyping(isSearching) }
                .accessibilityLabel("Search the classics")
            if !replay.search.isEmpty {
                Button { replay.search = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(palette.muted) }
                    .buttonStyle(.plain).accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSearching ? palette.accent : palette.border))
    }

    private var filter: some View {
        let isActive = replay.era != nil || replay.theme != nil
        return Menu {
            Picker("Era", selection: $replay.era) {
                Text("Every Era").tag(ClassicEra?.none)
                ForEach(ClassicEra.allCases) { Text($0.title).tag(ClassicEra?.some($0)) }
            }
            .pickerStyle(.inline)
            Picker("Theme", selection: $replay.theme) {
                Text("Every Theme").tag(ClassicTheme?.none)
                ForEach(ClassicTheme.allCases) { Text($0.title).tag(ClassicTheme?.some($0)) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11, weight: .semibold))
                Text(isActive ? "Filtered" : "Filter").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(isActive ? Color.white : palette.text)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(isActive ? palette.accent : palette.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isActive ? Color.clear : palette.border))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Filter by era and theme")
    }

    private func row(_ game: ClassicGame) -> some View {
        let chosen = game.id == replay.classic?.id
        return Button { replay.open(game.id) } label: {
            HStack(alignment: .center, spacing: 10) {
                Text(game.year).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(palette.gold)
                VStack(alignment: .leading, spacing: 3) {
                    Text(game.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(game.players).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(game.result.replacingOccurrences(of: "-", with: "–")).font(.system(size: 12, weight: .bold)).foregroundStyle(palette.text)
                    Text("\(game.moveCount) moves").font(.system(size: 11)).foregroundStyle(palette.muted)
                }
                .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(chosen ? palette.accentSoft : palette.inset, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(chosen ? palette.accent : palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { if let copy = try? game.archived() { Button("Export PGN…") { replay.export(copy) } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// The open classic: what happened, and its turning points. The move list takes the same place.
struct ClassicStory: View {
    @ObservedObject var replay: ReplayModel
    @Binding var showsMoves: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Choices(values: [(false, "Story"), (true, "Moves")], selection: $showsMoves, label: "Show")
                    Spacer()
                    small("plus.square.on.square", "Copy to My Games") { replay.copyToMyGames() }
                    small("square.and.arrow.up", "Export PGN") { if let game = replay.current { replay.export(game) } }
                }
                .padding([.horizontal, .top], 14)
                if showsMoves {
                    MoveList(game: replay.timeline.game, current: replay.timeline.currentMoveIndex, marks: replay.marks) { replay.jump(to: $0 + 1) }.padding(.bottom, 8)
                } else if let game = replay.classic {
                    ScrollView { story(game).padding(.horizontal, 16).padding(.bottom, 14) }.id(game.id)
                }
            }
        }
    }

    private func story(_ game: ClassicGame) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(game.name).font(.system(size: 16, weight: .bold)).foregroundStyle(palette.text)
                Text("\(game.white) – \(game.black)").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.secondary)
                Text("\(game.event == game.place ? "" : game.event + ", ")\(game.place) \(game.year)")
                Text("\(game.eco) · \(game.opening)")
                Text("\(game.moveCount) moves · \(game.ended)")
            }
            .font(.system(size: 11.5)).foregroundStyle(palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            Text(game.story).font(.system(size: 12.5)).foregroundStyle(palette.text).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Eyebrow("Turning points")
                ForEach(game.moments) { chip($0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ moment: ClassicGame.Moment) -> some View {
        let isShown = replay.timeline.ply == moment.ply
        return Button { replay.jump(to: moment.ply) } label: {
            HStack(spacing: 8) {
                Text(moment.label).font(.system(size: 11.5, weight: .bold)).monospacedDigit()
                    .foregroundStyle(isShown ? Color.white : palette.gold)
                    .padding(.horizontal, 8).frame(minWidth: 74, minHeight: 21)
                    .background(isShown ? palette.accent : palette.gold.opacity(0.14), in: Capsule())
                Text(moment.title).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(moment.note)
        .accessibilityLabel("\(moment.label), \(moment.title)")
        .accessibilityHint("Shows this position on the board. \(moment.note)")
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }

    private func small(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(palette.secondary).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// Explains a turning point while it is on the board.
struct MomentNote: View {
    let moment: ClassicGame.Moment
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(moment.label) · \(moment.title)").font(.system(size: 13, weight: .bold)).foregroundStyle(palette.gold)
            Text(moment.note).font(.system(size: 12.5)).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 400, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.card.opacity(0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.border))
        .accessibilityElement(children: .combine)
    }
}

struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
        }
    }
}
