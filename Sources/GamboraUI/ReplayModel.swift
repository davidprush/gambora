import AppKit
import GamboraAI
import GamboraCore
import GamboraRenderer
import GamboraReplay
import SwiftUI
import UniformTypeIdentifiers

/// The Replay Studio: the archive, the open game and its timeline.
@MainActor
public final class ReplayModel: ObservableObject {
    public let store: ArchiveStore?
    public let board = BoardController()
    private let settings: AppSettings

    @Published public private(set) var games: [ArchivedGame] = []
    @Published public private(set) var current: ArchivedGame?
    @Published public private(set) var timeline = ReplayTimeline(game: Game())
    /// A problem, shown in red.
    @Published public var message: String?
    /// Something worth knowing about the last import.
    @Published public private(set) var note: String?
    @Published public private(set) var isAnalysing = false
    var onBranch: ((Game) -> Void)?

    init(store: ArchiveStore?, settings: AppSettings) {
        self.store = store
        self.settings = settings
        board.onKey = { [weak self] key in self?.press(key) ?? false }
        board.onFrame = { [weak self] seconds in self?.advance(seconds) ?? false }
        refresh()
        if let first = games.first { open(first.id) }
    }

    public func refresh() {
        games = store?.games ?? []
        if let id = current?.id {
            if let updated = games.first(where: { $0.id == id }) { current = updated } else if let first = games.first { open(first.id) } else {
                current = nil
                timeline = ReplayTimeline(game: Game())
                present()
            }
        } else if let first = games.first { open(first.id) }
    }

    public func open(_ id: UUID, ply: Int = 0) {
        guard let game = games.first(where: { $0.id == id }) else { return }
        do {
            let speed = timeline.speed
            timeline = ReplayTimeline(game: try game.game(), ply: ply)
            timeline.speed = speed
            current = game
            message = nil
            note = nil
        } catch {
            message = "This saved game could not be read. \(error.localizedDescription)"
        }
        present()
    }

    // MARK: Timeline

    public var marks: [Int: MoveMark] { current?.analysis?.marks ?? [:] }

    public func scrub(to value: Double) { change { $0.scrub(to: value) } }
    public func settle() { change { $0.settle() } }
    public func jump(to ply: Int) { change { $0.jump(to: ply) } }
    public func stepBack() { change { $0.stepBack() } }
    public func stepForward() { change { $0.stepForward() } }
    public func togglePlay() { change { $0.togglePlay() } }
    public func setSpeed(_ speed: Double) { change { $0.speed = speed } }

    /// Left and right step through the game, and Space plays or pauses.
    private func press(_ key: BoardKey) -> Bool {
        switch key {
        case .left: stepBack()
        case .right: stepForward()
        case .select: togglePlay()
        default: return false
        }
        return true
    }

    private func change(_ body: (inout ReplayTimeline) -> Void) {
        body(&timeline)
        present()
    }

    private func advance(_ seconds: Double) -> Bool {
        guard timeline.isMoving else { return false }
        timeline.tick(seconds)
        present()
        return timeline.isMoving
    }

    /// Text such as "24. Qxh7+ !" for the move being shown.
    var status: String {
        guard timeline.count > 0 else { return "No game open" }
        guard let current = timeline.currentMoveIndex else { return "Replay · Start" }
        return "Replay · Move \(current / 2 + 1) of \((timeline.count + 1) / 2)"
    }

    public var caption: String? {
        guard let index = timeline.currentMoveIndex else { return nil }
        let position = timeline.game.positions[index], move = timeline.game.moves[index]
        let number = "\(position.fullmoveNumber)\(position.sideToMove == .white ? "." : "…") "
        return number + move.san + (marks[index]?.symbol ?? "")
    }

    private func present() {
        let frame = timeline.frame
        board.hold(before: frame.before, move: frame.move?.move, progress: frame.progress)
        var marked: [Square: BoardMark] = [:]
        if let index = timeline.currentMoveIndex {
            let move = timeline.game.moves[index].move
            if settings.values.lastMove {
                marked[move.from, default: []].insert(.lastMove)
                marked[move.to, default: []].insert(.lastMove)
            }
            if frame.move != nil, move.isCapture, frame.progress < 0.7 { marked[move.to, default: []].insert(.capture) }
        }
        if settings.values.checkGlow, frame.move == nil, frame.before.isCheck {
            marked[frame.before.kingSquare(frame.before.sideToMove), default: []].insert(.check)
        }
        board.marks = marked
        board.arc = frame.move.map { HintArc(from: $0.move.from, to: $0.move.to) }
        board.arcLabel = frame.move == nil ? nil : caption
    }

    public func branch() {
        var game = timeline.branch()
        // A finished position has nothing left to play, so step back until there is.
        while game.isOver, game.undo() {}
        timeline.isPlaying = false
        onBranch?(game)
    }

    // MARK: Archive

    public func analyse() {
        guard var game = current, !isAnalysing, let parsed = try? game.game() else { return }
        isAnalysing = true
        Task.detached(priority: .userInitiated) { [weak self] in
            game.analysis = GameAnalysis.run(parsed)
            let done = game
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isAnalysing = false
                try? self.store?.save(done)
                self.refresh()
            }
        }
    }

    public func delete(_ id: UUID) {
        do { try store?.delete(id) } catch { message = "The game could not be deleted. \(error.localizedDescription)" }
        if current?.id == id { current = nil }
        refresh()
    }

    public func export(_ game: ArchivedGame) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = game.title.replacingOccurrences(of: "/", with: "-") + ".pgn"
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try game.pgn.write(to: url, atomically: true, encoding: .utf8) } catch { message = "The PGN could not be saved. \(error.localizedDescription)" }
    }

    public func importPGN() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try importData(Data(contentsOf: url)) } catch { message = "The PGN could not be opened. \(error.localizedDescription)" }
    }

    public func importData(_ data: Data) throws { try importText(PGN.text(data)) }

    public func importText(_ text: String) throws {
        let game = try ArchivedGame(importing: text), hasMore = try PGN.parse(text).hasMoreGames
        try store?.save(game)
        refresh()
        open(game.id)
        if hasMore { note = "This file holds more than one game. The first one was imported." }
    }
}
