import AppKit
import GamboraAI
import GamboraCore
import GamboraRenderer
import GamboraReplay
import SwiftUI
import UniformTypeIdentifiers

/// The two shelves of the Replay Studio.
public enum ReplayCollection: String, CaseIterable, Sendable { case classics, mine, familyAlbum }

/// The Replay Studio: the classics, the archive, the open game and its timeline.
@MainActor
public final class ReplayModel: ObservableObject {
    public let store: ArchiveStore?
    public let board = BoardController()
    private let settings: AppSettings

    public let classics: [ClassicGame]
    @Published public private(set) var collection = ReplayCollection.classics
    /// The open classic, or nil while one of the player's games is open.
    @Published public private(set) var classic: ClassicGame?
    @Published public var search = ""
    @Published public var era: ClassicEra?
    @Published public var theme: ClassicTheme?
    @Published public private(set) var games: [ArchivedGame] = []
    @Published public var favouritesOnly = false
    @Published public private(set) var current: ArchivedGame?
    @Published public private(set) var timeline = ReplayTimeline(game: Game())
    /// A problem, shown in red.
    @Published public var message: String?
    /// Something worth knowing about the last import.
    @Published public private(set) var note: String?
    @Published public private(set) var isAnalysing = false
    var onBranch: ((Game) -> Void)?
    /// Told about every move that touches down. The ending comes with the last one.
    var onLanding: ((PlayedMove, GameOutcome?) -> Void)?
    /// Move marks of classics, kept until the app closes.
    private var classicMarks: [UUID: GameAnalysis] = [:]
    /// The game and move that were open when the other shelf was chosen.
    private var places: [ReplayCollection: (id: UUID, ply: Int)] = [:]

    init(store: ArchiveStore?, settings: AppSettings) {
        self.store = store
        self.settings = settings
        classics = ClassicGames.all
        board.onKey = { [weak self] key in self?.press(key) ?? false }
        board.onFrame = { [weak self] seconds in self?.advance(seconds) ?? false }
        // Someone who has played or imported games finds them first. Everyone else starts with the classics.
        if classics.isEmpty || store?.games.contains(where: { !$0.isSample }) == true { collection = .mine }
        refresh()
        openFirst()
    }

    private func openFirst() {
        if let id = collection == .classics ? classics.first?.id : games.first?.id { open(id) } else {
            classic = nil
            current = nil
            timeline = ReplayTimeline(game: Game())
            present()
        }
    }

    /// Shared family games (Pass & Play, remote matches, or games between family profiles).
    public var familyGames: [ArchivedGame] {
        games.filter { $0.isFamilyGame && (!favouritesOnly || $0.isFavourite == true) }
    }

    public func setFamilyNote(_ note: String, for id: UUID) {
        try? store?.setFamilyNote(note, for: id)
        refresh()
    }

    public func toggleFavourite(for id: UUID) {
        try? store?.toggleFavourite(for: id)
        refresh()
    }

    /// Classics that match the search and the filter.
    public var shownClassics: [ClassicGame] {
        classics.filter { (era == nil || $0.era == era) && (theme == nil || $0.themes.contains(theme!)) && $0.matches(search) }
    }

    /// Changes the shelf and goes back to what was open there.
    public func show(_ next: ReplayCollection) {
        guard next != collection else { return }
        if let current { places[collection] = (current.id, timeline.ply) }
        collection = next
        if let place = places[next], next == .classics || games.contains(where: { $0.id == place.id }) { open(place.id, ply: place.ply) } else { openFirst() }
    }

    public func refresh() {
        games = store?.games ?? []
        guard collection == .mine || collection == .familyAlbum else { return }
        if let id = current?.id {
            if let updated = games.first(where: { $0.id == id }) { current = updated } else if let first = games.first { open(first.id) } else {
                current = nil
                timeline = ReplayTimeline(game: Game())
                present()
            }
        } else if let first = games.first { open(first.id) }
    }

    public func open(_ id: UUID, ply: Int = 0) {
        let found = classics.first { $0.id == id }
        do {
            guard let game = try found.map({ try archived($0) }) ?? games.first(where: { $0.id == id }) else { return }
            let recorded = try found?.game() ?? game.game()
            let speed = timeline.speed
            timeline = ReplayTimeline(game: recorded, ply: ply)
            timeline.speed = speed
            current = game
            classic = found
            if found != nil { collection = .classics } else if collection == .classics { collection = .mine }
            message = nil
            note = nil
        } catch {
            message = "This saved game could not be read. \(error.localizedDescription)"
        }
        present()
    }

    private func archived(_ classic: ClassicGame) throws -> ArchivedGame {
        var game = try classic.archived()
        game.analysis = classicMarks[classic.id]
        return game
    }

    // MARK: Timeline

    /// The turning point on the board right now.
    public var moment: ClassicGame.Moment? {
        guard timeline.value == Double(timeline.ply) else { return nil }
        return classic?.moments.first { $0.ply == timeline.ply }
    }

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
        let before = timeline.landed
        body(&timeline)
        present()
        soundLanding(from: before)
    }

    /// A move that touched down is heard, and so is a step back. A jump over many moves sounds once.
    private func soundLanding(from before: Int) {
        let landed = timeline.landed
        guard landed != before, landed > 0 else { return }
        onLanding?(timeline.game.moves[landed - 1], landed > before && landed == timeline.count ? timeline.game.outcome : nil)
    }

    private func advance(_ seconds: Double) -> Bool {
        guard timeline.isMoving else { return false }
        let before = timeline.landed
        timeline.tick(seconds)
        present()
        soundLanding(from: before)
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
                if self.classics.contains(where: { $0.id == done.id }) {
                    // Classics are read-only, so their marks are not written anywhere.
                    self.classicMarks[done.id] = done.analysis
                    if self.current?.id == done.id { self.current = done }
                } else {
                    try? self.store?.save(done)
                    self.refresh()
                }
            }
        }
    }

    /// Puts a copy of the open classic among the player's games.
    public func copyToMyGames() {
        guard let classic, let store else { return }
        let ply = timeline.ply
        do {
            let copy = try classic.archived(id: UUID())
            try store.save(copy)
            refresh()
            open(copy.id, ply: ply)
            note = "Copied to My Games."
        } catch { message = "The game could not be copied. \(error.localizedDescription)" }
    }

    /// Classics cannot be deleted.
    public func delete(_ id: UUID) {
        guard !classics.contains(where: { $0.id == id }) else { return }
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
