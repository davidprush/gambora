import GamboraAI
import GamboraCore
import GamboraReplay
import SwiftUI

public enum LearnSection: String, CaseIterable, Identifiable, Sendable {
    case puzzles, progress
    public var id: String { rawValue }
    var title: String { self == .puzzles ? "Puzzles" : "Family progress" }
}

/// Learn tab: Guided Puzzles (24 built-in + personal + optional Daily 3) and Family Progress (local profiles).
struct LearnView: View {
    static func profileCaption(_ profile: PlayerProfile, sparringAvailable: Bool = SparringFeature.isAvailable) -> String {
        if profile.isLearner { return "Learner · Coach \(profile.coachDefault.title)" }
        return sparringAvailable ? "Player · Sparring ≈\(profile.sparringLevel)" : "Player"
    }

    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.palette) private var palette

    @State private var section: LearnSection = .puzzles
    @State private var selectedPuzzleID: String?
    @State private var puzzlePosition: Position = .start
    @State private var puzzleStep: Int = 0
    @State private var hintStep: Int = 0
    @State private var feedback: String?
    @State private var isSolved = false
    @State private var puzzleSelection: Square?
    @State private var dailyOnly = false

    @State private var newNickname = ""
    @State private var newAvatar = "♞"
    @State private var newIsLearner = true
    @State private var profileError: String?

    private var allPuzzles: [ChessPuzzle] {
        let base = model.puzzles.personal + model.builtInPuzzles
        return dailyOnly ? BuiltInPuzzles.dailyThree(from: model.builtInPuzzles) : base
    }

    private var currentPuzzle: ChessPuzzle? {
        if let id = selectedPuzzleID, let found = allPuzzles.first(where: { $0.id == id }) { return found }
        return allPuzzles.first
    }

    var body: some View {
        if !model.assistancePolicy.allowsLearnTab {
            VStack(spacing: 14) {
                Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(palette.gold)
                Text("Learn tab is paused during an active LAN match").font(.system(size: 18, weight: .bold))
                Text("Fair Play Lock keeps puzzles and progress closed until the LAN match ends.").font(.system(size: 13)).foregroundStyle(palette.muted)
                Button("Return to match") { model.tab = .play }.buttonStyle(.app(.primary))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow("Learn & Play Together")
                        Text(section == .puzzles ? "Guided Puzzles" : "Our Chess Progress").font(.system(size: 20, weight: .bold))
                    }
                    Spacer()
                    Choices(values: [(LearnSection.puzzles, "Puzzles"), (.progress, "Family progress")], selection: $section, label: "Learn section")
                    Button("Pass & Play…") { model.showsPassPlaySetup = true }.buttonStyle(.app(.primary))
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(palette.card)
                Divider().overlay(palette.border)

                if section == .puzzles {
                    puzzlesBody
                } else {
                    progressBody
                }
            }
            .onAppear { loadFirstIfNeeded() }
        }
    }

    private var puzzlesBody: some View {
        HStack(spacing: 14) {
            // Left list
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(allPuzzles.count) puzzles").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Toggle("Daily 3", isOn: $dailyOnly).toggleStyle(SwitchStyle(gap: 6))
                    }
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(allPuzzles) { p in
                                let chosen = currentPuzzle?.id == p.id
                                let solved = model.activeProfile.solvedPuzzleIDs.contains(p.id)
                                Button { open(p) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: solved ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(solved ? palette.green : palette.muted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(p.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                            Text("\(p.theme.title) · \(p.difficulty.title)").font(.system(size: 10.5)).foregroundStyle(palette.muted)
                                        }
                                        Spacer()
                                    }
                                    .padding(9)
                                    .background(chosen ? palette.accentSoft : palette.inset, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chosen ? palette.accent : palette.border))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(width: 290)

            // Center interactive board preview
            Card(padding: 14) {
                if let puzzle = currentPuzzle {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Eyebrow(puzzle.source)
                                Text(puzzle.prompt).font(.system(size: 15, weight: .bold))
                            }
                            Spacer()
                            Pill(text: puzzle.difficulty.title)
                        }
                        PuzzleBoardGrid(
                            position: puzzlePosition,
                            selected: puzzleSelection,
                            hintSquare: hintStep >= 2 ? Squares.parse(puzzle.hint2Square) : nil,
                            onTap: { sq in handlePuzzleTap(sq, puzzle: puzzle) }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        if let feedback {
                            Text(feedback)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(isSolved ? palette.green : palette.gold)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(palette.inset, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }

            // Right hint ladder & actions
            Card(padding: 16) {
                if let puzzle = currentPuzzle {
                    VStack(alignment: .leading, spacing: 12) {
                        Eyebrow("Guided hints")
                        Text(puzzle.title).font(.system(size: 17, weight: .bold))
                        hintRow(1, "Ask a question", hintStep >= 1 ? puzzle.hint1 : "Tap Next hint for a gentle nudge.")
                        hintRow(2, "Highlight the piece", hintStep >= 2 ? "Look at the piece on \(puzzle.hint2Square)." : "Marks the key piece on the board.")
                        hintRow(3, "Reveal the solution", hintStep >= 3 ? puzzle.hint3Reason : "Shows the winning move and why it works.")

                        HStack(spacing: 8) {
                            Button("Next hint") { hintStep = min(3, hintStep + 1) }
                                .buttonStyle(.app(.primary, wide: true))
                                .disabled(hintStep >= 3 || isSolved)
                            Button("Reset") { open(puzzle) }
                                .buttonStyle(.app(.plain, wide: true))
                        }
                        Spacer()
                        Divider().overlay(palette.border)
                        HStack {
                            Text("Solved by \(model.activeProfile.nickname)").font(.system(size: 12)).foregroundStyle(palette.muted)
                            Spacer()
                            Text("\(model.activeProfile.puzzlesSolved)").font(.system(size: 13, weight: .bold, design: .monospaced))
                        }
                        Button("Next puzzle →") { openNext(after: puzzle) }.buttonStyle(.app(.plain, wide: true))
                    }
                }
            }
            .frame(width: 310)
        }
        .padding(14)
    }

    private func hintRow(_ num: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(num)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(hintStep >= num ? palette.onAccent : palette.muted)
                .frame(width: 22, height: 22)
                .background(hintStep >= num ? palette.accent : palette.raised, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 9))
    }

    private var progressBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Profile cards
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(model.profiles.db.profiles) { profile in
                        let isActive = profile.id == model.activeProfile.id
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Text(profile.avatar)
                                    .font(.system(size: 18, weight: .bold))
                                    .frame(width: 40, height: 40)
                                    .background(palette.accentSoft, in: Circle())
                                    .foregroundStyle(palette.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.nickname).font(.system(size: 16, weight: .bold))
                                    Text(LearnView.profileCaption(profile))
                                        .font(.system(size: 11.5)).foregroundStyle(palette.muted)
                                }
                                Spacer()
                                if isActive {
                                    Pill(text: "Active", filled: true)
                                } else {
                                    Button("Use") { model.selectProfile(profile.id) }.buttonStyle(.app)
                                }
                            }
                            HStack(spacing: 10) {
                                statBox("\(profile.gamesFinished)", "Games")
                                statBox("\(profile.puzzlesSolved)", "Puzzles")
                                statBox("\(profile.gamesReviewed)", "Reviewed")
                            }
                        }
                        .padding(14)
                        .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isActive ? palette.accent : palette.border))
                    }
                }

                // Family head-to-head & shared goal
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow("Played together")
                        Text("\(model.profiles.db.family.gamesPlayed) family games · \(model.profiles.db.family.draws) draws")
                            .font(.system(size: 16, weight: .bold))
                    }
                    Spacer()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Shared goal: review \(model.profiles.db.family.sharedReviewGoal) games (\(model.profiles.db.family.sharedReviewsCompleted)/\(model.profiles.db.family.sharedReviewGoal))")
                            .font(.system(size: 12, weight: .semibold))
                        ProgressView(value: Double(min(model.profiles.db.family.sharedReviewsCompleted, model.profiles.db.family.sharedReviewGoal)),
                                     total: Double(max(1, model.profiles.db.family.sharedReviewGoal)))
                            .frame(width: 240)
                    }
                    Button("New family game") { model.showsPassPlaySetup = true }.buttonStyle(.app(.primary))
                }
                .padding(16)
                .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 12))

                // Achievements
                Text("Achievements").font(.system(size: 15, weight: .bold))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(AchievementID.allCases) { ach in
                        let earned = model.activeProfile.achievements.contains(ach)
                        HStack(spacing: 10) {
                            Text(ach.symbol)
                                .font(.system(size: 18, weight: .bold))
                                .frame(width: 36, height: 36)
                                .background(earned ? palette.accentSoft : palette.inset, in: RoundedRectangle(cornerRadius: 9))
                                .foregroundStyle(earned ? palette.accent : palette.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ach.title).font(.system(size: 13, weight: .semibold))
                                Text(ach.detail).font(.system(size: 11)).foregroundStyle(palette.muted)
                            }
                            Spacer()
                            Pill(text: earned ? "Earned" : "In progress", color: earned ? palette.green : palette.muted)
                        }
                        .padding(11)
                        .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
                    }
                }

                // Add local profile
                if model.profiles.db.profiles.count < PlayerProfile.maxProfiles {
                    HStack(spacing: 10) {
                        Field(prompt: "New profile nickname", text: $newNickname, onFocus: { model.isTyping = $0 })
                            .frame(width: 220)
                        Picker("Avatar", selection: $newAvatar) {
                            ForEach(PlayerProfile.builtInAvatars, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().frame(width: 60)
                        Toggle("Learner", isOn: $newIsLearner).toggleStyle(SwitchStyle(gap: 6))
                        Button("Add profile") {
                            do {
                                try model.addProfile(nickname: newNickname, avatar: newAvatar, isLearner: newIsLearner)
                                newNickname = ""
                                profileError = nil
                            } catch {
                                profileError = "Choose a unique non-empty nickname (up to 4 profiles)."
                            }
                        }
                        .buttonStyle(.app(.primary))
                        if let profileError {
                            Text(profileError).font(.system(size: 11)).foregroundStyle(palette.red)
                        }
                    }
                    .padding(12)
                    .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(16)
        }
    }

    private func statBox(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 18, weight: .bold, design: .monospaced))
            Text(label).font(.system(size: 11)).foregroundStyle(palette.muted)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: 8))
    }

    private func loadFirstIfNeeded() {
        if selectedPuzzleID == nil, let first = allPuzzles.first { open(first) }
    }

    private func open(_ puzzle: ChessPuzzle) {
        selectedPuzzleID = puzzle.id
        puzzlePosition = puzzle.startPosition ?? .start
        puzzleStep = 0
        hintStep = 0
        feedback = nil
        isSolved = false
        puzzleSelection = nil
    }

    private func openNext(after puzzle: ChessPuzzle) {
        let list = allPuzzles
        guard let idx = list.firstIndex(where: { $0.id == puzzle.id }) else { return }
        open(list[(idx + 1) % list.count])
    }

    private func handlePuzzleTap(_ sq: Square, puzzle: ChessPuzzle) {
        guard !isSolved else { return }
        if let from = puzzleSelection {
            let candidates = puzzlePosition.legalMoves(from: from).filter { $0.to == sq }
            if let move = candidates.first(where: { $0.promotion == .queen }) ?? candidates.first {
                puzzleSelection = nil
                switch puzzle.check(move: move, in: puzzlePosition, stepIndex: puzzleStep) {
                case .solved(let san, let reason):
                    puzzlePosition.make(move)
                    isSolved = true
                    feedback = "Solved! \(san) — \(reason)"
                    model.recordPuzzleSolved(puzzle)
                case .stepCorrect(let san, let reply):
                    puzzlePosition.make(move)
                    puzzleStep += 1
                    if let reply {
                        puzzlePosition.make(reply)
                        puzzleStep += 1
                    }
                    feedback = "\(san) is right — keep going!"
                case .incorrect(let san):
                    feedback = "\(san) isn’t the sharpest move here. Try again or tap Next hint."
                case .illegal:
                    break
                }
                return
            }
        }
        if let piece = puzzlePosition.piece(at: sq), piece.side == puzzlePosition.sideToMove {
            puzzleSelection = sq
        } else {
            puzzleSelection = nil
        }
    }
}

/// Clean interactive 2D board for fast, zero-stutter puzzle practice on the Learn tab.
private struct PuzzleBoardGrid: View {
    let position: Position
    let selected: Square?
    let hintSquare: Square?
    let onTap: (Square) -> Void
    @Environment(\.palette) private var palette

    private var flip: Bool { position.sideToMove == .black }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let cell = side / 8
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { col in
                            let rank = flip ? row : (7 - row)
                            let file = flip ? (7 - col) : col
                            let sq = rank * 8 + file
                            let isLight = (file + rank) % 2 == 1
                            let isSel = selected == sq
                            let isHint = hintSquare == sq
                            ZStack {
                                Rectangle().fill(isLight ? Color(hex: 0xD8C49C) : Color(hex: 0x5C6B82))
                                if isSel { Rectangle().fill(palette.accent.opacity(0.45)) }
                                if isHint { Rectangle().strokeBorder(palette.gold, lineWidth: 3) }
                                if let piece = position.piece(at: sq) {
                                    Text(symbol(for: piece))
                                        .font(.system(size: cell * 0.64))
                                        .foregroundStyle(piece.side == .white ? Color.white : Color(hex: 0x11151E))
                                        .shadow(color: .black.opacity(piece.side == .white ? 0.55 : 0.15), radius: 1.5, y: 1)
                                }
                            }
                            .frame(width: cell, height: cell)
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(sq) }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.border))
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func symbol(for piece: Piece) -> String {
        switch (piece.side, piece.kind) {
        case (.white, .king): return "♔"
        case (.white, .queen): return "♕"
        case (.white, .rook): return "♖"
        case (.white, .bishop): return "♗"
        case (.white, .knight): return "♘"
        case (.white, .pawn): return "♙"
        case (.black, .king): return "♚"
        case (.black, .queen): return "♛"
        case (.black, .rook): return "♜"
        case (.black, .bishop): return "♝"
        case (.black, .knight): return "♞"
        case (.black, .pawn): return "♟"
        }
    }
}
