import AppKit
import Combine
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraRenderer
import GamboraReplay
import SwiftUI

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case play, lan, replay, ai
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .play: return "Play"
        case .lan: return "LAN Match"
        case .replay: return "Replay Studio"
        case .ai: return "AI Opponent"
        }
    }
}

public enum Opponent: Equatable, Sendable {
    case computer, local, lan
}

/// The state of the app and the only place that changes the game being played.
@MainActor
public final class AppModel: ObservableObject {
    public let settings: AppSettings
    public let board = BoardController()
    public let lan: LANSession
    public let replay: ReplayModel
    let sound = SoundPlayer()

    @Published public var tab = AppTab.play
    @Published public private(set) var game = Game()
    @Published public private(set) var opponent = Opponent.computer
    /// The side the player controls against the computer or over the network.
    @Published public private(set) var side = Side.white
    @Published public private(set) var tier = AITier.club
    @Published public private(set) var selection: Square?
    @Published public private(set) var promotionChoices: [Move] = []
    @Published public private(set) var hint: Hint?
    @Published public private(set) var isFindingHint = false
    @Published public private(set) var isThinking = false
    /// White-positive centipawns and the depth reached.
    @Published public private(set) var evaluation: (score: Int, depth: Int, mate: Int?) = (0, 0, nil)
    @Published public private(set) var clocks: (white: Double, black: Double)?
    @Published public private(set) var evaluatorName = "PeSTO CPU"
    @Published public var notice: String?
    @Published public var showsNewGame = false
    @Published public var showsResult = false
    @Published public var joinText = ""
    /// While text is being typed, single-key menu shortcuts are off.
    @Published public var isTyping = false
    @Published public var settingsSection = SettingsSection.appearance

    private let player: ChessAI
    private let analyst: ChessAI
    private var playerStop = StopFlag()
    private var analystStop = StopFlag()
    private var hintStop = StopFlag()
    private var gameID = UUID()
    private var isSaved = false
    private var seed: UInt64 = 1
    private var clockTimer: Timer?
    private var lastTick = Date()
    private var links: Set<AnyCancellable> = []
    /// Tests turn background work and sound off.
    private let isQuiet: Bool

    public init(settings given: AppSettings? = nil, archive: ArchiveStore? = nil, quiet: Bool = false) {
        let settings = given ?? AppSettings()
        self.settings = settings
        isQuiet = quiet
        lan = LANSession()
        player = ChessAI(tableBits: 19)
        analyst = ChessAI(tableBits: 17)
        let store = archive ?? (try? ArchiveStore())
        replay = ReplayModel(store: store, settings: settings)
        tier = settings.values.tier

        settings.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.refreshMarks() }
        }.store(in: &links)
        replay.onBranch = { [weak self] game in self?.branch(game) }
        lan.onChange = { [weak self] in self?.lanChanged() }
        lan.onEvent = { [weak self] event in self?.lanEvent(event) }
        board.onClick = { [weak self] hit in self?.click(hit) }
        board.isLive = { [weak self] square in self?.isLive(square) ?? false }

        start(opponent: .computer, side: .white, minutes: settings.values.clockMinutes)
        if !quiet {
            Task.detached(priority: .utility) { [weak self] in
                let name = Backends.make(.automatic).name
                await MainActor.run { [weak self] in self?.evaluatorName = name }
            }
        }
    }

    // MARK: Reading

    public var preferences: Preferences { settings.values }
    public var isPlayersTurn: Bool {
        guard !game.isOver, promotionChoices.isEmpty else { return false }
        switch opponent {
        case .local: return true
        case .computer: return game.position.sideToMove == side
        case .lan: return game.position.sideToMove == side && (lan.state == .connected || lan.state == .reconnecting)
        }
    }

    public func name(of who: Side) -> String {
        switch opponent {
        case .local: return who.name
        case .computer: return who == side ? "You · \(who.name)" : "Gambora AI · \(tier.title)"
        case .lan: return who == side ? "You · \(who.name)" : (lan.engine?.opponentName ?? "Guest") + " · \(who.name)"
        }
    }

    public var status: String {
        if let outcome = game.outcome { return outcome.winner.map { "\($0.name) wins · \(outcome.reason.title)" } ?? "Draw · \(outcome.reason.title)" }
        let number = game.position.fullmoveNumber
        if opponent == .lan, lan.state == .reconnecting { return "Reconnecting · Move \(number)" }
        return "\(game.position.sideToMove.name) to move · Move \(number)"
    }

    var evaluationText: String {
        if let outcome = game.outcome { return outcome.winner == .white ? "1–0" : outcome.winner == .black ? "0–1" : "½–½" }
        if let mate = evaluation.mate { return "M\(abs(mate))" }
        return String(format: "%+.1f", Double(evaluation.score) / 100)
    }

    var evaluationSummary: String {
        if let outcome = game.outcome { return outcome.winner.map { "\($0.name) won" } ?? "Drawn game" }
        if let mate = evaluation.mate { return "\(mate > 0 ? "White" : "Black") mates in \(abs(mate))" }
        let score = evaluation.score
        let words = abs(score) < 40 ? "Even game" : "\(score > 0 ? "White" : "Black") \(abs(score) < 120 ? "slightly better" : abs(score) < 300 ? "better" : "winning")"
        return evaluation.depth > 0 ? "\(words) · depth \(evaluation.depth)" : words
    }

    /// Share of the bar that is white, from 0 to 1.
    var evaluationShare: Double {
        if let outcome = game.outcome { return outcome.winner == .white ? 1 : outcome.winner == .black ? 0 : 0.5 }
        if let mate = evaluation.mate { return mate > 0 ? 0.97 : 0.03 }
        return min(0.96, max(0.04, 1 / (1 + exp(-Double(evaluation.score) / 230))))
    }

    // MARK: Starting games

    public func start(opponent: Opponent, side: Side, minutes: Int, from start: Game = Game()) {
        cancelWork()
        if opponent != .lan, lan.engine != nil { lan.leave() }
        self.opponent = opponent
        self.side = side
        tier = settings.values.tier
        game = start
        gameID = UUID()
        isSaved = false
        seed = UInt64(truncatingIfNeeded: gameID.hashValue)
        clocks = minutes > 0 ? (Double(minutes * 60), Double(minutes * 60)) : nil
        evaluation = (0, 0, nil)
        showsResult = false
        notice = nil
        clearSelection()
        board.show(game.position)
        if preferences.flipsForBlack || opponent == .lan { board.face(opponent == .local ? .white : side, animated: !isQuiet) }
        refreshMarks()
        startClock()
        analyse()
        thinkIfNeeded(after: 0.5)
    }

    /// Plays on from a replay position against the computer. The side to move is the player's.
    func branch(_ game: Game) {
        start(opponent: .computer, side: game.position.sideToMove, minutes: 0, from: game)
        tab = .play
        notice = "Playing on from move \(game.position.fullmoveNumber). The archived game is unchanged."
    }

    // MARK: Board input

    private func isLive(_ square: Square) -> Bool {
        guard isPlayersTurn else { return false }
        if let selection, game.position.legalMoves(from: selection).contains(where: { $0.to == square }) { return true }
        return game.position.piece(at: square)?.side == game.position.sideToMove
    }

    public func click(_ hit: OrbitCamera.Hit) {
        guard isPlayersTurn else { return }
        let position = game.position
        if let square = hit.piece, position.piece(at: square)?.side == position.sideToMove {
            // A click on your own piece always means that piece, even when it hides a target square.
            select(square == selection ? nil : square)
            return
        }
        if let selection {
            let targets = position.legalMoves(from: selection)
            for square in [hit.piece, hit.board].compactMap({ $0 }) {
                let moves = targets.filter { $0.to == square }
                if moves.count > 1 {
                    promotionChoices = moves.sorted { $0.promotion!.rawValue > $1.promotion!.rawValue }
                    refreshMarks()
                    return
                }
                if let move = moves.first {
                    play(move)
                    return
                }
            }
        }
        if let square = hit.board, position.piece(at: square)?.side == position.sideToMove { select(square) } else { select(nil) }
    }

    public func select(_ square: Square?) {
        selection = square
        refreshMarks()
    }

    public func choosePromotion(_ kind: PieceKind) {
        guard let move = promotionChoices.first(where: { $0.promotion == kind }) else { return }
        promotionChoices = []
        play(move)
    }

    public func cancelPromotion() {
        promotionChoices = []
        clearSelection()
    }

    private func clearSelection() {
        selection = nil
        promotionChoices = []
        hint = nil
        isFindingHint = false
        hintStop.raise()
        refreshMarks()
    }

    /// Plays a move for the side whose turn it is on this Mac.
    public func play(_ move: Move) {
        guard isPlayersTurn else { return }
        if opponent == .lan {
            guard lan.play(move) else { return }
        }
        commit(move)
    }

    private func commit(_ move: Move) {
        let before = game.position
        guard game.play(move) else { return }
        clearSelection()
        let seconds = isQuiet ? 0 : board.animate(move, from: before)
        if isQuiet { board.show(game.position) }
        refreshMarks()
        if game.moves.count == 1 { lastTick = Date() }
        playSound(move, after: seconds)
        if game.isOver { finish() } else {
            analyse()
            thinkIfNeeded(after: seconds + 0.12)
        }
    }

    private func playSound(_ move: Move, after seconds: Double) {
        guard !isQuiet else { return }
        let check = game.position.isCheck || game.isOver, values = preferences
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds * 0.86) { [weak self] in
            if values.clack { self?.sound.play(move.isCapture ? .capture : .move, volume: values.volume) }
            if check, values.chime { self?.sound.play(.chime, volume: values.volume) }
        }
    }

    func refreshMarks() {
        let position = game.position, values = preferences
        var marks: [Square: BoardMark] = [:]
        if values.lastMove, let last = game.lastMove {
            marks[last.from, default: []].insert(.lastMove)
            marks[last.to, default: []].insert(.lastMove)
        }
        if values.checkGlow, position.isCheck { marks[position.kingSquare(position.sideToMove), default: []].insert(.check) }
        if let selection {
            marks[selection, default: []].insert(.selected)
            if values.legalMoves {
                for move in position.legalMoves(from: selection) {
                    marks[move.to, default: []].insert(move.isCapture ? .capture : .move)
                    if move.isEnPassant { marks[position.sideToMove == .white ? move.to - 8 : move.to + 8, default: []].insert(.capture) }
                }
            }
        }
        if let hint {
            marks[hint.move.from, default: []].insert(.hint)
            marks[hint.move.to, default: []].insert(.hint)
        }
        board.marks = marks
        board.arc = hint.map { HintArc(from: $0.move.from, to: $0.move.to) }
        board.arcLabel = hint.map { "Hint · " + $0.san }
    }

    // MARK: Computer

    private func thinkIfNeeded(after delay: Double) {
        guard opponent == .computer, !game.isOver, game.position.sideToMove != side, !isQuiet else { return }
        let stop = StopFlag()
        playerStop = stop
        isThinking = true
        let configuration = AIConfiguration(tier: tier, thinkingTime: preferences.thinkingTime, personality: preferences.personality, seed: seed)
        let position = game.position, history = game.history, player = player, id = gameID, count = game.moves.count
        let started = Date()
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = player.chooseMove(position, history: history, configuration: configuration, stop: stop)
            let rest = delay - Date().timeIntervalSince(started)
            if rest > 0 { try? await Task.sleep(nanoseconds: UInt64(rest * 1e9)) }
            await MainActor.run { [weak self] in
                guard let self, !stop.isRaised, self.gameID == id, self.game.moves.count == count else { return }
                self.isThinking = false
                if let move = result?.move { self.commit(move) }
            }
        }
    }

    private func analyse() {
        analystStop.raise()
        let stop = StopFlag()
        analystStop = stop
        guard !isQuiet else { return }
        let position = game.position, history = game.history, analyst = analyst
        Task.detached(priority: .utility) { [weak self] in
            guard let result = analyst.analyse(position, history: history, nodes: 250_000, stop: stop), !stop.isRaised else { return }
            await MainActor.run { [weak self] in
                guard let self, !stop.isRaised else { return }
                withAnimation(.easeOut(duration: 0.35)) { self.evaluation = (result.score, result.depth, result.mateIn) }
            }
        }
    }

    private func cancelWork() {
        playerStop.raise()
        analystStop.raise()
        hintStop.raise()
        isThinking = false
        isFindingHint = false
    }

    // MARK: Commands

    public var canUndo: Bool {
        switch opponent {
        case .local: return !game.moves.isEmpty
        case .computer: return game.moves.contains { $0.piece.side == side }
        case .lan: return lan.state == .connected && lan.engine?.sentUndo == nil && game.moves.contains { $0.piece.side == side }
        }
    }

    public func undo() {
        guard canUndo else { return }
        if opponent == .lan {
            if lan.requestUndo() { notice = "Undo requested. Waiting for the other player." }
            return
        }
        cancelWork()
        // Against the computer, go back to the player's own turn.
        let count = opponent == .local || game.moves.last?.piece.side == side ? 1 : 2
        game.undo(count: count)
        afterUndo()
        thinkIfNeeded(after: 0.6)
    }

    private func afterUndo() {
        showsResult = false
        isSaved = false
        gameID = UUID()
        clearSelection()
        board.show(game.position)
        refreshMarks()
        analyse()
    }

    public var canHint: Bool { isPlayersTurn && !isFindingHint }

    public func requestHint() {
        guard canHint else { return }
        if hint != nil {
            hint = nil
            refreshMarks()
            return
        }
        let stop = StopFlag()
        hintStop = stop
        isFindingHint = true
        analystStop.raise()
        let position = game.position, history = game.history, analyst = analyst
        Task.detached(priority: .userInitiated) { [weak self] in
            let found = analyst.hint(position, history: history, stop: stop)
            await MainActor.run { [weak self] in
                guard let self, !stop.isRaised else { return }
                self.isFindingHint = false
                self.show(found)
                self.analyse()
            }
        }
    }

    public func show(_ hint: Hint?) {
        self.hint = hint
        selection = nil
        refreshMarks()
    }

    public func resign() {
        guard !game.isOver, !game.moves.isEmpty else { return }
        if opponent == .lan { guard lan.resign() else { return } }
        cancelWork()
        game.finish(.resignation, loser: opponent == .local ? game.position.sideToMove : side)
        finish()
    }

    private func finish() {
        cancelWork()
        clearSelection()
        showsResult = true
        saveGame()
    }

    private func saveGame() {
        guard !isSaved, game.moves.count >= 2, let store = replay.store else { return }
        isSaved = true
        let game = game, id = gameID
        let title: String
        switch opponent {
        case .computer: title = "\(tier.title) AI"
        case .local: title = "Two players"
        case .lan: title = "LAN · \(lan.engine?.opponentName ?? "Guest")"
        }
        func label(_ who: Side) -> String {
            opponent == .local ? who.name : who == side ? preferences.playerName : (opponent == .computer ? "Gambora AI (\(tier.title))" : lan.engine?.opponentName ?? "Guest")
        }
        var saved = ArchivedGame(id: id, title: title, game: game, white: label(.white), black: label(.black),
                                 event: opponent == .lan ? "LAN match" : "Casual game")
        try? store.save(saved)
        replay.refresh()
        guard !isQuiet else { return }
        // Marks and scores are added when the short analysis is done.
        Task.detached(priority: .utility) { [weak self] in
            saved.analysis = GameAnalysis.run(game)
            let done = saved
            await MainActor.run { [weak self] in
                try? store.save(done)
                self?.replay.refresh()
            }
        }
    }

    public func openInReplay() {
        showsResult = false
        replay.refresh()
        replay.open(gameID)
        tab = .replay
    }

    // MARK: Clock

    private func startClock() {
        clockTimer?.invalidate()
        clockTimer = nil
        lastTick = Date()
        guard clocks != nil, !isQuiet else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tickClock() } }
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    /// The clock starts with the first move, and time lost to a dropped connection is not counted.
    func tickClock(now: Date = Date()) {
        let elapsed = now.timeIntervalSince(lastTick)
        lastTick = now
        guard var clocks, !game.isOver, !game.moves.isEmpty, elapsed > 0 else { return }
        if opponent == .lan, lan.state != .connected { return }
        let mover = game.position.sideToMove
        if mover == .white { clocks.white = max(0, clocks.white - elapsed) } else { clocks.black = max(0, clocks.black - elapsed) }
        self.clocks = clocks
        if opponent == .lan { lan.setClocks(white: clocks.white, black: clocks.black) }
        let left = mover == .white ? clocks.white : clocks.black
        guard left <= 0 else { return }
        if opponent == .lan {
            // The other Mac reports its own flag.
            guard mover == side, lan.flagLocal() else { return }
        }
        game.finish(.timeout, loser: mover)
        finish()
    }

    // MARK: LAN

    public func hostMatch(side: Side, minutes: Int) {
        lan.host(name: preferences.playerName.isEmpty ? "Player" : preferences.playerName, side: side, minutes: minutes > 0 ? minutes : nil)
    }

    /// Joins with the text in the code field.
    public func joinMatch(_ nearby: NearbyMatch? = nil) {
        guard let code = MatchCode(joinText) else {
            notice = nearby == nil ? "Enter a code like GMB-4829, or paste the invite link." : "Enter the code shown on the host Mac, then join."
            return
        }
        notice = nil
        lan.join(code: code, name: preferences.playerName.isEmpty ? "Player" : preferences.playerName, endpoint: nearby?.endpoint)
    }

    /// Opens an invite. The code is filled in, and the player confirms with Join, so a link never ends a running game by itself.
    public func open(_ url: URL) {
        tab = .lan
        guard let code = DeepLink.parse(url) else {
            notice = "This invite link is not valid. Ask the host for the code."
            return
        }
        joinText = code.link.absoluteString
        notice = "Invite \(code) is ready. Press Join to connect."
        lan.startBrowsing()
    }

    private func lanChanged() {
        objectWillChange.send()
        guard opponent == .lan, let engine = lan.engine else { return }
        if engine.game.moves != game.moves { syncFromLAN() }
    }

    private func syncFromLAN() {
        guard let engine = lan.engine else { return }
        let next = engine.game
        if next.moves.count == game.moves.count + 1, Array(next.moves.dropLast()) == game.moves, let move = next.lastMove {
            commit(move)
            if let given = engine.clocks { clocks = given }
        } else if next.moves != game.moves {
            game = next
            afterUndo()
            if let given = engine.clocks { clocks = given }
        }
        if let outcome = next.outcome, game.outcome == nil {
            game.finish(outcome.reason, loser: outcome.winner?.other)
            finish()
        }
    }

    private func lanEvent(_ event: MatchEngine.Event) {
        guard let engine = lan.engine else { return }
        switch event {
        case .started:
            start(opponent: .lan, side: engine.localSide, minutes: engine.minutes ?? 0, from: engine.game)
            if let given = engine.clocks { clocks = given }
            notice = "Connected to \(engine.opponentName ?? "the other Mac"). You play \(engine.localSide.name)."
            tab = .play
        case .synced:
            syncFromLAN()
            notice = "Back in sync with \(engine.opponentName ?? "the other Mac")."
        case .opponentMoved, .undone, .ended:
            if event == .undone(1) || event == .undone(2) { notice = "Undo accepted." }
            syncFromLAN()
        case .undoDeclined: notice = "The other player declined the undo."
        case .drawDeclined: notice = "The other player declined the draw."
        case .opponentLeft: notice = "The other player left the match."
        case .undoRequested, .drawOffered, .latency, .incompatible: break
        }
    }

    public func answerUndo(_ accept: Bool) {
        lan.answerUndo(accept: accept)
        syncFromLAN()
    }

    public func offerDraw() { if lan.offerDraw() { notice = "Draw offered. Waiting for the other player." } }

    public func answerDraw(_ accept: Bool) {
        lan.answerDraw(accept: accept)
        syncFromLAN()
    }

    public func leaveMatch() {
        lan.leave()
        if opponent == .lan, !game.isOver { start(opponent: .computer, side: .white, minutes: preferences.clockMinutes) }
        notice = nil
    }

    // MARK: Pictures

    /// Puts the model into an exact state for window pictures and tests.
    public func stage(game: Game, opponent: Opponent = .computer, side: Side = .white, tier: AITier = .master, selection: Square? = nil,
                      hint: Hint? = nil, evaluation: (score: Int, depth: Int, mate: Int?) = (0, 0, nil), clocks: (white: Double, black: Double)? = nil) {
        start(opponent: opponent, side: side, minutes: 0, from: game)
        self.tier = tier
        self.selection = selection
        self.hint = hint
        self.evaluation = evaluation
        self.clocks = clocks
        refreshMarks()
    }
}
