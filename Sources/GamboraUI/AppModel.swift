import AppKit
import Combine
import GamboraAI
import GamboraAudio
import GamboraCore
import GamboraNet
import GamboraRenderer
import GamboraReplay
import SwiftUI

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case play, learn, lan, replay, ai
    public var id: String { rawValue }
    var title: String {
        switch self {
        case .play: return "Play"
        case .learn: return "Learn"
        case .lan: return "LAN Match"
        case .replay: return "Replay Studio"
        case .ai: return "AI Opponent"
        }
    }
}

public enum Opponent: Equatable, Sendable {
    case computer, local, lan
}

/// Why a LAN match stopped before its end.
public enum Interruption: Equatable, Sendable {
    case left, lost
}

/// Something to confirm before a running game ends.
public struct Question {
    public enum Answer: Sendable { case cancel, discard, save }
    public let title: String
    public let detail: String
    /// Button that goes ahead.
    public let confirm: String
    /// Button that puts the unfinished game into the archive first, when that makes sense.
    public let save: String?
    let action: @MainActor () -> Void
}

/// The state of the app and the only place that changes the game being played.
@MainActor
public final class AppModel: ObservableObject {
    public let settings: AppSettings
    public let board = BoardController()
    public let lan: LANSession
    public let replay: ReplayModel
    public let sound: SoundPlayer
    public let hud: HUDPanelManager
    public let chat: LANChatModel

    @Published public var tab = AppTab.play {
        // Bonjour looks for matches only while the LAN page is open, or while a join is under way.
        didSet {
            if tab == .learn, !assistancePolicy.allowsLearnTab { tab = .play; return }
            if tab != .lan, lan.isBrowsing, lan.state != .joining { lan.stopBrowsing() }
        }
    }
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
    @Published public var latestEmote: LANEmoteEvent?
    @Published public var lanShowsTailscale = false
    @Published public var showsNewGame = false
    @Published public var showsResult = false
    /// Rules and colour for the next match hosted here. They lock when the match opens.
    @Published public var hostRules = MatchRules.standard
    @Published public var hostSide = Side.white
    /// Locked rules of the LAN match on the board.
    @Published public private(set) var matchRules: MatchRules?
    @Published public var joinText = ""
    /// While text is being typed, single-key menu shortcuts are off.
    @Published public var isTyping = false
    @Published public var settingsSection = SettingsSection.appearance
    @Published public private(set) var interruption: Interruption?
    @Published public private(set) var question: Question?
    /// Name of the other player, kept after the connection is gone.
    @Published public private(set) var lanOpponent = "the other player"
    @Published public var showsMoveEntry = false
    /// Added in 1.4.0: Learn & Play Together state.
    public let profiles: ProfileStore
    public let puzzles: PuzzleStore
    public let builtInPuzzles: [ChessPuzzle]
    public let coachEngine = CoachEngine(tableBits: 16)
    public let sparringOpponent = SparringOpponent(tableBits: 16)
    @Published public private(set) var activeProfile: PlayerProfile
    @Published public var showsPassPlaySetup = false
    @Published public private(set) var activeOdds: OddsConfig = .equal
    @Published public private(set) var whiteProfileID: UUID?
    @Published public private(set) var blackProfileID: UUID?
    @Published public var passPlayCoachSide: Side? = nil
    @Published public var passPlayAutoRotate: Bool = true
    /// True only for a game started from Pass & Play setup, so ordinary local games keep the 1.3.0 board orientation.
    public private(set) var passPlaySession = false
    @Published public private(set) var isTurningBoard = false
    @Published public private(set) var heldMove: (move: Move, verdict: CoachVerdict)?
    @Published public private(set) var lastCoachVerdict: CoachVerdict?
    @Published public private(set) var coachAnnotations: [BoardAnnotation] = []
    @Published public private(set) var activeHintLadder: HintLadder?
    @Published public private(set) var hintLadderStep: Int = 0
    @Published public private(set) var isEvaluatingCoach = false
    private var coachStop = StopFlag()
    var sparringUsedInGame = false
    private var coachingUsedInGame = false
    @Published public var moveEntry = ""
    @Published public private(set) var moveEntryError: String?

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
    /// After a restart the clock waits until the player does something.
    private var isClockHeld = false
    /// Moves the game already had when it was set up here.
    private var firstPly = 0
    private var links: Set<AnyCancellable> = []
    /// Tests turn background work and sound off.
    private let isQuiet: Bool
    /// Lets a quiet model evaluate positions, so tests can see what a match allows.
    var analysesWhenQuiet = false
    /// The game that is set up at launch makes no sound.
    private var isReady = false

    public init(settings given: AppSettings? = nil, archive: ArchiveStore? = nil, quiet: Bool = false) {
        let settings = given ?? AppSettings()
        self.settings = settings
        let profileURL = archive.map { $0.folder.appending(path: "profiles.json") } ?? ProfileStore.defaultURL
        let puzzleURL = archive.map { $0.folder.appending(path: "personal-puzzles.json") } ?? PuzzleStore.defaultURL
        let profStore = ProfileStore(fileURL: profileURL)
        self.profiles = profStore
        self.puzzles = PuzzleStore(fileURL: puzzleURL)
        self.builtInPuzzles = BuiltInPuzzles.loadAll()
        self.activeProfile = profStore.activeProfile
        isQuiet = quiet
        sound = SoundPlayer(isSilent: quiet)
        lan = LANSession()
        hud = HUDPanelManager(settings: settings)
        chat = LANChatModel(session: lan)
        player = ChessAI(tableBits: 19)
        analyst = ChessAI(tableBits: 17)
        let store = archive ?? (try? ArchiveStore())
        replay = ReplayModel(store: store, settings: settings)
        tier = settings.values.tier

        settings.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.refreshMarks() }
        }.store(in: &links)
        settings.$values.map(\.audio).removeDuplicates().sink { [weak self] in self?.sound.settings = $0 }.store(in: &links)
        replay.onLanding = { [weak self] played, ending in
            guard let self else { return }
            self.sound.playReplay(SoundEvent.sounds(for: played, ending: ending), pan: self.replay.board.pan(of: played.move.to))
        }
        replay.onBranch = { [weak self] game in self?.branch(game) }
        lan.onChange = { [weak self] in self?.lanChanged() }
        lan.onEvent = { [weak self] event in self?.lanEvent(event) }
        if store != nil {
            let peerURL = URL.applicationSupportDirectory.appending(path: "Gambora/approved-peers.json")
            lan.approvedPeers = ApprovedPeerStore(fileURL: peerURL)
        } else {
            lan.approvedPeers = .inMemory()
        }
        lan.remoteReconnectWindow = settings.values.remoteReconnectExtended ? 180.0 : 90.0
        lan.onEmote = { [weak self] ev in
            guard let self, self.settings.values.showEmotes else { return }
            self.latestEmote = ev
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.latestEmote?.id == ev.id { self?.latestEmote = nil }
            }
        }
        board.onClick = { [weak self] hit in self?.click(hit) }
        board.onTarget = { [weak self] hit in self?.target(hit) }
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.lan.retryAfterDenial() }.store(in: &links)
        board.onKey = { [weak self] key in self?.press(key) ?? false }
        chat.isOnScreen = { [weak self] in self.map { $0.tab == .play && $0.hud.isOpen(.chat) } ?? false }
        chat.onArrival = { [weak self] in self?.sound.play(.select) }
        // Seeing the messages counts as reading them, whichever way the panel was opened.
        Publishers.Merge(hud.objectWillChange, $tab.map { _ in () }).receive(on: DispatchQueue.main).sink { [weak self] in
            if let self, self.chat.isOnScreen() { self.chat.markRead() }
        }.store(in: &links)

        resumeOrStart()
        isReady = true
        if !quiet {
            Task.detached(priority: .utility) { [weak self] in
                let name = Backends.make(.automatic).name
                await MainActor.run { [weak self] in self?.evaluatorName = name }
            }
        }
    }

    // MARK: Reading

    public var preferences: Preferences { settings.values }
    public var evaluatorUsesGPU: Bool { evaluatorName == "MLX GPU" }

    /// The player has made a move that would be lost if the game were replaced.
    public var hasGameInProgress: Bool {
        !game.isOver && game.moves.dropFirst(firstPly).contains { opponent == .local || $0.piece.side == side }
    }

    /// Preview helper for GamboraRenderTool (no sockets).
    public func stageRemoteEmotePreview(emote: LANEmote, latencyMs: Double) {
        opponent = .lan
        lan.stageRemoteEmotePreview(latencyMs: latencyMs)
        latestEmote = LANEmoteEvent(emote: emote, fromOpponent: true)
    }

    public var isPlayersTurn: Bool {
        guard !game.isOver, promotionChoices.isEmpty else { return false }
        switch opponent {
        case .local: return true
        case .computer: return game.position.sideToMove == side
        case .lan: return game.position.sideToMove == side && (lan.state == .connected || lan.state == .reconnecting || isStaged && interruption == nil)
        }
    }

    public func name(of who: Side) -> String {
        switch opponent {
        case .local: return who.name
        case .computer: return who == side ? "You · \(who.name)" : "Gambora AI · \(tier.title)"
        case .lan: return who == side ? "You · \(who.name)" : lanOpponent + " · \(who.name)"
        }
    }

    /// True while a lost LAN connection may still come back.
    var isReconnecting: Bool { opponent == .lan && !game.isOver && lan.state == .reconnecting }

    /// White's lead in points. It is counted on the board, so promotions and set-up positions are right.
    var materialLead: Int {
        PieceKind.allCases.reduce(0) { sum, kind in
            sum + kind.points * (game.position.bitboard(.white, kind).nonzeroBitCount - game.position.bitboard(.black, kind).nonzeroBitCount)
        }
    }

    public var status: String {
        if let outcome = game.outcome { return outcome.winner.map { "\($0.name) wins · \(outcome.reason.title)" } ?? "Draw · \(outcome.reason.title)" }
        let number = game.position.fullmoveNumber
        if opponent == .lan, lan.state == .reconnecting { return "Reconnecting · Move \(number)" }
        return "\(game.position.sideToMove.name) to move · Move \(number)"
    }

    var evaluationText: String {
        if isEvaluationLocked { return "Locked" }
        if let outcome = game.outcome { return outcome.winner == .white ? "1–0" : outcome.winner == .black ? "0–1" : "½–½" }
        if let mate = evaluation.mate { return "M\(abs(mate))" }
        return String(format: "%+.1f", Double(evaluation.score) / 100)
    }

    var evaluationSummary: String {
        if isEvaluationLocked { return isKeptByPeer ? "Off for both players in this match" : "Off on this Mac in this match" }
        if let outcome = game.outcome { return outcome.winner.map { "\($0.name) won" } ?? "Drawn game" }
        if let mate = evaluation.mate { return "\(mate > 0 ? "White" : "Black") mates in \(abs(mate))" }
        let score = evaluation.score
        let words = abs(score) < 40 ? "Even game" : "\(score > 0 ? "White" : "Black") \(abs(score) < 120 ? "slightly better" : abs(score) < 300 ? "better" : "winning")"
        return evaluation.depth > 0 ? "\(words) · depth \(evaluation.depth)" : words
    }

    /// Share of the bar that is white, from 0 to 1.
    var evaluationShare: Double {
        if isEvaluationLocked { return 0.5 }
        if let outcome = game.outcome { return outcome.winner == .white ? 1 : outcome.winner == .black ? 0 : 0.5 }
        if let mate = evaluation.mate { return mate > 0 ? 0.97 : 0.03 }
        return min(0.96, max(0.04, 1 / (1 + exp(-Double(evaluation.score) / 230))))
    }

    // MARK: Fair play

    /// The rules of a match hold until its game is over. Then the game can be analysed freely.
    private func isLocked(_ allowed: KeyPath<MatchRules, Bool>) -> Bool { opponent == .lan && !game.isOver && matchRules?[keyPath: allowed] == false }

    public var assistancePolicy: AssistancePolicy {
        AssistancePolicy(isActiveLAN: opponent == .lan && !game.isOver, rules: matchRules)
    }

    public var activeCoachMode: CoachMode {
        guard assistancePolicy.allowsCoach else { return .off }
        if opponent == .local, let only = passPlayCoachSide, game.position.sideToMove != only {
            return .off
        }
        return settings.values.coachMode
    }

    public var isHintLocked: Bool { !assistancePolicy.allowsHints }
    public var isEvaluationLocked: Bool { !assistancePolicy.allowsEvaluation }
    /// A match without takebacks has none after its end either, because the result stands on both Macs.
    public var isUndoLocked: Bool { opponent == .lan && matchRules?.allowTakebacks == false }

    /// Rules to show with a running match. A clock without increment is shown that way when the other Mac cannot add one.
    public var lockedRules: MatchRules? {
        guard opponent == .lan, !game.isOver, let matchRules else { return nil }
        return isKeptByPeer ? matchRules : matchRules.withoutIncrement
    }

    /// False when the other Mac runs an older version, which cannot lock anything.
    var isKeptByPeer: Bool { isStaged || lan.engine?.peerKeepsRules != false || matchRules?.withoutIncrement == .open(minutes: matchRules?.minutes) }

    // MARK: Starting games

    /// Replaces the game at once. Use request(opponent:side:minutes:) where a running game should be confirmed first.
    public func start(opponent: Opponent, side: Side, minutes: Int, from start: Game = Game(), rules: MatchRules? = nil) {
        begin(opponent: opponent, side: side, clocks: minutes > 0 ? (Double(minutes * 60), Double(minutes * 60)) : nil, from: start, firstPly: start.moves.count, rules: rules)
        if isReady { sound.play(.gameStart) }
    }

    private func begin(opponent: Opponent, side: Side, clocks: (white: Double, black: Double)?, from start: Game, firstPly: Int,
                       tier: AITier? = nil, id: UUID = UUID(), holdsClock: Bool = false, rules: MatchRules? = nil) {
        cancelWork()
        if opponent != .lan, lan.engine != nil { lan.leave() }
        self.opponent = opponent
        matchRules = opponent == .lan ? rules : nil
        hud.isLANMatch = opponent == .lan
        isStaged = false
        self.side = side
        self.tier = tier ?? settings.values.tier
        self.firstPly = firstPly
        isClockHeld = holdsClock
        interruption = nil
        question = nil
        showsMoveEntry = false
        game = start
        gameID = id
        isSaved = false
        seed = UInt64(truncatingIfNeeded: gameID.hashValue)
        self.clocks = clocks
        evaluation = (0, 0, nil)
        showsResult = false
        notice = nil
        heldMove = nil
        lastCoachVerdict = nil
        coachAnnotations = []
        activeHintLadder = nil
        hintLadderStep = 0
        isTurningBoard = false
        passPlaySession = false
        sparringUsedInGame = activeSparringOpponent != nil
        coachingUsedInGame = (settings.values.coachMode != .off)
        if opponent == .lan {
            activeOdds = .equal
            if tab == .learn { tab = .play }
        }
        clearSelection()
        board.show(game.position)
        if preferences.flipsForBlack || opponent == .lan { board.face(opponent == .local ? .white : side, animated: !isQuiet) }
        refreshMarks()
        startClock()
        keepGame()
        analyse()
        thinkIfNeeded(after: 0.5)
    }

    /// Starts a new game from a menu or button. A running game is confirmed first.
    public func request(opponent: Opponent, side: Side, minutes: Int) {
        confirmReplacing("Start a new game?") { [weak self] in
            self?.start(opponent: opponent, side: side, minutes: minutes)
            self?.tab = .play
        }
    }

    /// Plays on from a replay position against the computer. The side to move is the player's.
    func branch(_ game: Game) {
        confirmReplacing("Play on from this move?") { [weak self] in
            self?.start(opponent: .computer, side: game.position.sideToMove, minutes: 0, from: game)
            self?.tab = .play
            self?.notice = "Playing on from move \(game.position.fullmoveNumber). The archived game is unchanged."
        }
    }

    // MARK: Keeping the running game

    private func confirmReplacing(_ title: String, _ action: @escaping @MainActor () -> Void) {
        guard hasGameInProgress else { return action() }
        let moves = (game.moves.count + 1) / 2
        question = Question(title: title, detail: "Your \(opponent == .lan ? "match with \(lanOpponent)" : "current game") is not finished after \(moves) \(moves == 1 ? "move" : "moves").",
                            confirm: "Discard Game", save: "Save It First", action: action)
    }

    public func answer(_ answer: Question.Answer) {
        guard let asked = question else { return }
        question = nil
        if answer == .save { stash() }
        if answer != .cancel { asked.action() }
    }

    /// Puts an unfinished game into the archive.
    private func stash() {
        guard hasGameInProgress else { return }
        saveGame()
        if opponent == .local {
            profiles.recordFinishedGame(whiteID: whiteProfileID, blackID: blackProfileID, winner: game.outcome?.score, isFamilyPassPlay: true)
            activeProfile = profiles.activeProfile
        } else if opponent == .computer {
            profiles.recordFinishedGame(whiteID: side == .white ? activeProfile.id : nil, blackID: side == .black ? activeProfile.id : nil, winner: game.outcome?.score, isFamilyPassPlay: false)
            if SparringFeature.isAvailable && sparringUsedInGame && !coachingUsedInGame && !activeOdds.isHandicap && firstPly == 0, let outcome = game.outcome {
                let score: Double = outcome.winner == nil ? 0.5 : (outcome.winner == side ? 1.0 : 0.0)
                profiles.recordSparringResult(profileID: activeProfile.id, score: score)
            }
            activeProfile = profiles.activeProfile
        }
    }

    /// Writes the running game to disk, or removes the copy when there is nothing to resume.
    private func keepGame() {
        let kind: CurrentGame.Kind = opponent == .computer ? .computer : opponent == .local ? .local : .lan
        let kept = game.isOver || game.moves.isEmpty ? nil
            : CurrentGame(id: gameID, kind: kind, side: side, tier: tier, game: game, clocks: clocks, opponentName: opponent == .lan ? lanOpponent : nil)
        try? replay.store?.keep(kept)
    }

    private func resumeOrStart() {
        guard let kept = replay.store?.keptGame(), let game = kept.game(), !game.isOver, !game.moves.isEmpty else {
            return start(opponent: .computer, side: .white, minutes: preferences.clockMinutes)
        }
        if kept.kind == .lan {
            // The connection cannot be brought back, so the moves are kept in the archive instead.
            self.game = game
            opponent = .lan
            side = kept.side
            gameID = kept.id
            lanOpponent = kept.opponentName ?? lanOpponent
            saveGame()
            start(opponent: .computer, side: .white, minutes: preferences.clockMinutes)
            notice = "Your unfinished LAN match with \(lanOpponent) is in the archive."
            return
        }
        begin(opponent: kept.kind == .local ? .local : .computer, side: kept.side, clocks: kept.clocks, from: game, firstPly: 0, tier: kept.tier,
              id: kept.id, holdsClock: kept.clocks != nil)
        notice = "Your game continues at move \(game.position.fullmoveNumber)." + (kept.clocks == nil ? "" : " The clock starts when you play.")
    }

    /// Called when the app closes. The game is on disk, and the other Mac hears that this one left.
    public func prepareToQuit() {
        keepGame()
        lan.leave()
    }

    // MARK: Board input

    /// What a click would do. Nothing reacts while it is not the player's turn.
    func target(_ hit: OrbitCamera.Hit) -> BoardTarget? {
        isPlayersTurn ? BoardPicker.target(hit, in: game.position, selection: selection) : nil
    }

    public func click(_ hit: OrbitCamera.Hit) {
        guard isPlayersTurn else { return }
        switch target(hit) {
        case .move(let square):
            let moves = game.position.legalMoves(from: selection!).filter { $0.to == square }
            if moves.count > 1 {
                promotionChoices = moves.sorted { $0.promotion!.rawValue > $1.promotion!.rawValue }
                refreshMarks()
            } else { play(moves[0]) }
        case .piece(let square):
            if square != selection { sound.play(.select, pan: board.pan(of: square)) }
            select(square == selection ? nil : square)
        case nil:
            if selection != nil { sound.play(.illegal) }
            select(nil)
        }
    }

    // MARK: Keyboard

    /// Arrow keys move a square cursor over the board, as seen from the near side. Return or Space picks and plays.
    func press(_ key: BoardKey) -> Bool {
        guard question == nil, interruption == nil, promotionChoices.isEmpty else { return false }
        switch key {
        case .select:
            guard let square = board.cursor else { return false }
            var hit = OrbitCamera.Hit()
            hit.board = square
            if game.position.piece(at: square) != nil { hit.piece = square }
            click(hit)
        case .cancel:
            guard board.cursor != nil || selection != nil else { return false }
            board.cursor = nil
            select(nil)
        default:
            let start = selection ?? game.lastMove?.to ?? game.position.kingSquare(side)
            let square = board.cursor.map { board.next($0, key) } ?? start
            board.cursor = square
            announce(board.describe(square))
        }
        return true
    }

    /// Plays a typed move: Nf3, exd5, O-O, or squares such as e2e4.
    public func submitMove() {
        let text = moveEntry.trimmingCharacters(in: .whitespacesAndNewlines), position = game.position
        guard !text.isEmpty else { return }
        guard isPlayersTurn else { return moveEntryError = "It is not your turn." }
        let castle = text.replacingOccurrences(of: "0", with: "O").uppercased()
        let coordinates = text.lowercased().filter { $0 != "-" && $0 != " " && $0 != "=" }
        let choices = position.legalMoves().filter { $0.isPromotion && String($0.uci.prefix(4)) == coordinates }
        let move = position.move(san: text) ?? position.move(san: text.prefix(1).uppercased() + text.dropFirst())
            ?? (castle.hasPrefix("O-O") ? position.move(san: castle) : nil) ?? position.move(uci: coordinates)
        guard move != nil || !choices.isEmpty else {
            sound.play(.illegal)
            return moveEntryError = "“\(text)” is not a legal move here."
        }
        moveEntry = ""
        moveEntryError = nil
        showsMoveEntry = false
        if let move, move.isPromotion || choices.isEmpty { return play(move) }
        selection = choices[0].from
        promotionChoices = choices.sorted { $0.promotion!.rawValue > $1.promotion!.rawValue }
        refreshMarks()
    }

    public func beginMoveEntry() {
        tab = .play
        moveEntry = ""
        moveEntryError = nil
        showsMoveEntry = true
    }

    /// Text for VoiceOver.
    private func announce(_ text: String) {
        guard !isQuiet, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// A move in words, such as "White knight f3 to e5, takes pawn. Check."
    static func spoken(_ played: PlayedMove, after game: Game) -> String {
        let move = played.move
        var text = move.isCastle ? "\(played.piece.side.name) castles \(move.to > move.from ? "kingside" : "queenside")"
            : "\(played.piece.side.name) \(played.piece.kind.name.lowercased()) \(Squares.name(move.from)) to \(Squares.name(move.to))"
        if let taken = played.captured { text += ", takes \(taken.kind.name.lowercased())" }
        if let kind = move.promotion { text += ", promotes to \(kind.name.lowercased())" }
        if let outcome = game.outcome { text += ". \(outcome.reason.title)" } else if game.position.isCheck { text += ". Check" }
        return text + "."
    }

    public func select(_ square: Square?) {
        if square != nil { isClockHeld = false }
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
        coachStop.raise()
        isEvaluatingCoach = false
        refreshMarks()
    }

    /// Plays a move for the side whose turn it is on this Mac.
    public func play(_ move: Move) {
        guard isPlayersTurn, !isTurningBoard else { return }
        if opponent == .lan {
            // The time up to now is the player's own. The increment comes on top of what is left.
            if clockTimer != nil { tickClock() }
            guard !game.isOver, lan.play(move) else { return }
            if let given = lan.engine?.clocks { clocks = given }
            commit(move)
            return
        }
        let mode = activeCoachMode
        if mode == .guided && !isQuiet {
            evaluateBeforeCommit(move)
            return
        }
        if mode == .quiet && !isQuiet {
            let pos = game.position, hist = game.history
            commit(move)
            evaluateQuietAfterCommit(move, before: pos, history: hist)
            return
        }
        commit(move)
    }

    private func commit(_ move: Move) {
        let before = game.position
        guard game.play(move) else { return }
        if isClockHeld { lastTick = Date() }
        isClockHeld = false
        notice = nil
        clearSelection()
        keepGame()
        if let played = game.moves.last { announce(AppModel.spoken(played, after: game)) }
        let seconds = isQuiet ? 0 : board.animate(move, from: before)
        if isQuiet { board.show(game.position) }
        refreshMarks()
        if game.moves.count == 1 { lastTick = Date() }
        // The sound comes when the piece touches the board.
        if let played = game.moves.last { sound.play(events: SoundEvent.sounds(for: played, ending: game.outcome), pan: board.pan(of: move.to), after: seconds * 0.86) }
        if let played = game.moves.last, played.move.isCastle {
            profiles.unlock(.safeKing, for: activeProfile.id)
            activeProfile = profiles.activeProfile
        }
        if game.isOver { finish() } else {
            if opponent == .local && passPlaySession && passPlayAutoRotate {
                let nextSide = game.position.sideToMove
                let delay = isQuiet ? 0 : (seconds + 0.08)
                if delay <= 0 || board.isStill {
                    board.face(nextSide, animated: false)
                } else {
                    isTurningBoard = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self, self.opponent == .local, !self.game.isOver else {
                            self?.isTurningBoard = false
                            return
                        }
                        self.board.face(nextSide, animated: true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) { [weak self] in
                            self?.isTurningBoard = false
                        }
                    }
                }
            }
            analyse()
            thinkIfNeeded(after: seconds + 0.12)
        }
    }

    /// The sound for a game that ends without a move on the board.
    private func playEnding() { sound.play(game.outcome?.winner == nil ? .draw : .checkmate) }

    // MARK: Fullscreen board

    /// The key F works on the Play page while nothing is being typed or asked.
    public var canToggleHUD: Bool {
        tab == .play && !isTyping && !showsNewGame && question == nil && interruption == nil && !showsMoveEntry && promotionChoices.isEmpty
    }

    /// Changes between the classic layout and the board that fills the window. Position, selection, camera and clocks go on untouched.
    public func toggleHUD() { hud.setOn(!hud.isOn) }

    public func toggleSound() { settings.values.audio.isOn.toggle() }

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
        if values.coachAnnotations && assistancePolicy.allowsCoach {
            for ann in coachAnnotations {
                switch ann.kind {
                case .riskyMove:
                    marks[ann.to, default: []].insert(.coachRisky)
                case .suggestedMove:
                    marks[ann.from, default: []].insert(.coachSuggested)
                    marks[ann.to, default: []].insert(.coachSuggested)
                case .keyPiece:
                    marks[ann.from, default: []].insert(.hint)
                }
            }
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
        // On a running clock the computer never spends more than a small share of what is left.
        let left = clocks.map { (side == .white ? $0.black : $0.white) / 25 } ?? .infinity
        let configuration = AIConfiguration(tier: tier, thinkingTime: max(0.05, min(preferences.thinkingTime, left)), personality: preferences.personality, seed: seed)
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
        guard !isEvaluationLocked else { return evaluation = (0, 0, nil) }
        guard !isQuiet || analysesWhenQuiet else { return }
        let position = game.position, history = game.history, analyst = analyst
        Task.detached(priority: .utility) { [weak self] in
            guard let result = analyst.analyse(position, history: history, nodes: 250_000, stop: stop), !stop.isRaised else { return }
            await MainActor.run { [weak self] in
                guard let self, !stop.isRaised, !self.isEvaluationLocked else { return }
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

    /// A game lost on time stays lost: there is no time left to play on with.
    public var canUndo: Bool {
        guard game.outcome?.reason != .timeout, !isUndoLocked else { return false }
        switch opponent {
        case .local: return !game.moves.isEmpty
        case .computer: return game.moves.contains { $0.piece.side == side }
        case .lan: return (lan.state == .connected || isStaged && interruption == nil) && lan.engine?.sentUndo == nil && game.moves.contains { $0.piece.side == side }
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
        keepGame()
        analyse()
    }

    public var canHint: Bool { isPlayersTurn && !isFindingHint && !isHintLocked }

    public func requestHint() {
        guard !isHintLocked else {
            hint = nil
            return refreshMarks()
        }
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
        self.hint = isHintLocked ? nil : hint
        selection = nil
        refreshMarks()
    }

    /// Asks before giving up the game.
    public func requestResign() {
        guard !game.isOver, !game.moves.isEmpty else { return }
        question = Question(title: "Resign this game?", detail: "\(opponent == .local ? "\(game.position.sideToMove.other.name) wins" : opponent == .lan ? "\(lanOpponent) wins" : "The computer wins"), and the game goes to the archive.",
                            confirm: "Resign", save: nil) { [weak self] in self?.resign() }
    }

    public func resign() {
        guard !game.isOver, !game.moves.isEmpty else { return }
        if opponent == .lan { guard lan.resign() else { return } }
        cancelWork()
        game.finish(.resignation, loser: opponent == .local ? game.position.sideToMove : side)
        playEnding()
        finish()
    }

    private func finish() {
        cancelWork()
        clearSelection()
        showsResult = true
        showsMoveEntry = false
        keepGame()
        saveGame()
    }

    private func saveGame() {
        guard !isSaved, game.moves.count >= (game.isOver ? 2 : 1), let store = replay.store else { return }
        isSaved = true
        let game = game, id = gameID
        let title: String
        switch opponent {
        case .computer: title = "\(tier.title) AI"
        case .local: title = "Two players"
        case .lan: title = "LAN · \(lanOpponent)"
        }
        func label(_ who: Side) -> String {
            opponent == .local ? who.name : who == side ? preferences.playerName : (opponent == .computer ? "Gambora AI (\(tier.title))" : lanOpponent)
        }
        var saved = ArchivedGame(id: id, title: title, game: game, white: label(.white), black: label(.black),
                                 event: opponent == .lan ? (lan.transport == .tailscaleDirect ? "Remote match" : "LAN match") : "Casual game",
                                 odds: activeOdds, whiteProfileID: whiteProfileID, blackProfileID: blackProfileID,
                                 isRemoteMatch: opponent == .lan && lan.transport == .tailscaleDirect)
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
        guard var clocks, !isClockHeld, !game.isOver, !game.moves.isEmpty, elapsed > 0 else { return }
        if opponent == .lan, lan.state != .connected { return }
        let mover = game.position.sideToMove
        if mover == .white { clocks.white = max(0, clocks.white - elapsed) } else { clocks.black = max(0, clocks.black - elapsed) }
        self.clocks = clocks
        if opponent == .lan { lan.setClocks(white: clocks.white, black: clocks.black) }
        let left = mover == .white ? clocks.white : clocks.black
        if opponent == .local || mover == side, AppModel.ticks(from: left + elapsed, to: left) { sound.play(.tick) }
        guard left <= 0 else { return }
        if opponent == .lan {
            // The other Mac reports its own flag.
            guard mover == side, lan.flagLocal() else { return }
        }
        game.finish(.timeout, loser: mover)
        playEnding()
        finish()
    }

    /// True once in every second of the last ten.
    static func ticks(from before: Double, to left: Double) -> Bool { left > 0 && left < 10 && before.rounded(.up) != left.rounded(.up) }

    // MARK: LAN

    /// The switch for local network access in System Settings.
    public static let localNetworkSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!

    /// Opens a match. Its rules cannot be changed from here on.
    public func hostMatch(side: Side, rules: MatchRules) {
        notice = nil
        joinText = ""
        lan.stopBrowsing()
        lan.host(name: preferences.playerName.isEmpty ? "Player" : preferences.playerName, side: side, rules: rules)
    }

    /// Joins with the text in the code field.
    public func joinMatch(_ nearby: NearbyMatch? = nil) {
        guard let code = MatchCode(joinText) else {
            notice = nearby == nil ? "Enter a code like GMB-4829KX, or paste the invite link." : "Enter the code shown on the host Mac, then join."
            return
        }
        notice = nil
        lan.join(code: code, name: preferences.playerName.isEmpty ? "Player" : preferences.playerName, match: nearby)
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
        chat.update()
        hud.isReconnecting = isReconnecting
        // Looking for matches goes on only while the LAN page is open or a join needs it.
        if tab != .lan, lan.isBrowsing, lan.state != .joining { lan.stopBrowsing() }
        guard opponent == .lan else { return }
        if let engine = lan.engine {
            if engine.game.moves != game.moves { syncFromLAN() }
        } else if case .failed = lan.state { interrupt(.lost) }
    }

    /// The other Mac is gone for good. The board stays as it is until the player chooses how to go on.
    private func interrupt(_ reason: Interruption) {
        guard !game.isOver, interruption == nil else { return }
        clearSelection()
        question = nil
        showsMoveEntry = false
        notice = nil
        interruption = reason
        tab = .play
        keepGame()
    }

    /// Ends an interrupted match as a win, because the other player did not come back.
    public func claimWin() {
        guard interruption != nil, !game.isOver else { return }
        interruption = nil
        game.finish(.abandoned, loser: side.other)
        playEnding()
        lan.leave()
        finish()
    }

    /// The computer takes over the other side. Position, clocks and colours stay the same.
    public func continueAgainstComputer() {
        guard opponent == .lan, !game.isOver else { return }
        let running = game, clocks = clocks
        lan.leave()
        begin(opponent: .computer, side: side, clocks: clocks, from: running, firstPly: 0)
        tab = .play
        notice = "Gambora AI · \(tier.title) plays on for \(lanOpponent)."
    }

    private func syncFromLAN() {
        guard let engine = lan.engine else { return }
        let next = engine.game
        if next.moves.count == game.moves.count + 1, Array(next.moves.dropLast()) == game.moves, let move = next.lastMove {
            commit(move)
            if let given = engine.clocks { clocks = given }
            lastTick = Date()
        } else if next.moves != game.moves {
            game = next
            afterUndo()
            if let given = engine.clocks { clocks = given }
        }
        if let outcome = next.outcome, game.outcome == nil {
            game.finish(outcome.reason, loser: outcome.winner?.other)
            playEnding()
            finish()
        }
    }

    private func lanEvent(_ event: MatchEngine.Event) {
        guard let engine = lan.engine else { return }
        switch event {
        case .started:
            // A game against the computer may still be running while a match waits for its guest.
            let hadGame = hasGameInProgress && opponent != .lan
            if hadGame { stash() }
            lanOpponent = engine.opponentName ?? "the other player"
            showsNewGame = false
            start(opponent: .lan, side: engine.localSide, minutes: engine.minutes ?? 0, from: engine.game, rules: engine.rules)
            if let given = engine.clocks { clocks = given }
            chat.reset()
            // An older version on the other Mac cannot chat, so the panel stays out of the way.
            if lan.chat.peerSupportsChat { hud.minimize(.chat) } else { hud.hide(.chat) }
            notice = "Connected to \(engine.opponentName ?? "the other Mac"). You play \(engine.localSide.name)." + (hadGame ? " Your other game is in the archive." : "")
                + (isKeptByPeer ? "" : " The other Mac runs an older version that cannot lock its aids" + (engine.rules.incrementSeconds > 0 ? ", so nobody gets an increment." : "."))
            tab = .play
        case .synced:
            syncFromLAN()
            notice = "Back in sync with \(engine.opponentName ?? "the other Mac")."
        case .opponentMoved, .undone, .ended:
            if event == .undone(1) || event == .undone(2) { notice = "Undo accepted." }
            syncFromLAN()
        case .undoDeclined: notice = "The other player declined the undo."
        case .drawDeclined: notice = "The other player declined the draw."
        case .opponentLeft:
            if game.isOver || opponent != .lan { notice = "The other player left the match." } else { interrupt(.left) }
        case .tamperingRefused: notice = "The other Mac sent a change that breaks the locked rules. It was ignored."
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

    /// Leaves from a button. A running match is confirmed first.
    public func requestLeave() {
        guard opponent == .lan, !game.isOver, lan.engine?.isReady == true else { return leaveMatch() }
        question = Question(title: "Leave the match?", detail: "\(lanOpponent) can claim the win. Your moves so far go to the archive.", confirm: "Leave Match", save: nil) { [weak self] in self?.leaveMatch() }
    }

    /// Ends the session. An unfinished match goes to the archive.
    public func leaveMatch() {
        let wasRunning = opponent == .lan && !game.isOver, isKept = wasRunning && !game.moves.isEmpty
        if isKept { saveGame() }
        lan.leave()
        if wasRunning { start(opponent: .computer, side: .white, minutes: preferences.clockMinutes) }
        notice = isKept ? "Your match with \(lanOpponent) is in the archive." : nil
    }

    // MARK: Pictures

    /// A staged LAN match has no session, so its connection is made up.
    private(set) var isStaged = false
    public var stagedLatency: Double?

    /// Puts the model into an exact state for window pictures and tests.
    public func stage(game: Game, opponent: Opponent = .computer, side: Side = .white, tier: AITier = .master, selection: Square? = nil,
                      hint: Hint? = nil, evaluation: (score: Int, depth: Int, mate: Int?) = (0, 0, nil), clocks: (white: Double, black: Double)? = nil,
                      interruption: Interruption? = nil, other: String = "Mira", rules: MatchRules? = nil) {
        start(opponent: opponent, side: side, minutes: 0, from: game, rules: rules)
        firstPly = 0
        lanOpponent = other
        isStaged = opponent == .lan
        self.interruption = interruption
        self.tier = tier
        self.selection = selection
        self.hint = isHintLocked ? nil : hint
        self.evaluation = isEvaluationLocked ? (0, 0, nil) : evaluation
        self.clocks = clocks
        refreshMarks()
    }
}

extension SoundEvent {
    /// What a move sounds like: the piece on the board, and then the most important thing it did.
    /// The ending is given only for the last move of a game.
    static func sounds(for played: PlayedMove, ending: GameOutcome?) -> [SoundEvent] {
        let landing: SoundEvent = played.move.isCastle ? .castle : played.captured != nil ? .capture : .move
        if ending?.reason == .checkmate { return [landing, .checkmate] }
        if let ending, ending.winner == nil { return [landing, .draw] }
        if played.move.isPromotion { return [landing, .promotion] }
        return played.san.hasSuffix("+") ? [landing, .check] : [landing]
    }

}

extension AppModel {
    // MARK: 1.4.0 Learn & Play Together

    public func startPassAndPlay(
        whiteProfileID: UUID?,
        blackProfileID: UUID?,
        odds: OddsConfig = .equal,
        clocks: (white: Double, black: Double)? = nil,
        coachMode: CoachMode = .off,
        coachOnlySide: Side? = nil,
        autoRotate: Bool = true
    ) {
        self.activeOdds = odds
        self.whiteProfileID = whiteProfileID
        self.blackProfileID = blackProfileID
        self.passPlayCoachSide = coachOnlySide
        self.passPlayAutoRotate = autoRotate
        settings.values.coachMode = coachMode
        settings.values.passPlayAutoRotate = autoRotate
        let startGame = Game(start: odds.startingPosition())
        begin(opponent: .local, side: .white, clocks: clocks, from: startGame, firstPly: 0)
        passPlaySession = true
        tab = .play
        if isReady { sound.play(.gameStart) }
    }

    public func startWithOdds(opponent: Opponent, side: Side, minutes: Int, odds: OddsConfig) {
        self.activeOdds = odds
        self.whiteProfileID = side == .white ? activeProfile.id : nil
        self.blackProfileID = side == .black ? activeProfile.id : nil
        let startGame = Game(start: odds.startingPosition())
        let clocks = minutes > 0 ? (Double(minutes * 60), Double(minutes * 60)) : nil
        begin(opponent: opponent, side: side, clocks: clocks, from: startGame, firstPly: 0)
        tab = .play
        if isReady { sound.play(.gameStart) }
    }

    @discardableResult
    public func evaluateCandidateForCoach(_ move: Move, mode: CoachMode? = nil, bestNodes: Int = 60_000, candidateNodes: Int = 40_000) -> CoachVerdict? {
        let effective = mode ?? activeCoachMode
        guard assistancePolicy.allowsCoach, effective != .off else { return nil }
        guard let verdict = coachEngine.evaluate(move: move, in: game.position, history: game.history, mode: effective, bestNodes: bestNodes, candidateNodes: candidateNodes) else {
            return nil
        }
        if verdict.shouldHold {
            heldMove = (move, verdict)
            coachAnnotations = verdict.annotations
            refreshMarks()
        } else {
            heldMove = nil
            lastCoachVerdict = verdict
            coachAnnotations = verdict.annotations
            refreshMarks()
        }
        return verdict
    }

    private func evaluateBeforeCommit(_ move: Move) {
        coachStop.raise()
        let stop = StopFlag()
        coachStop = stop
        isEvaluatingCoach = true
        let position = game.position, history = game.history, engine = coachEngine
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.70) { stop.raise() }
        Task.detached(priority: .userInitiated) { [weak self] in
            let verdict = engine.evaluate(move: move, in: position, history: history, mode: .guided, stop: stop)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isEvaluatingCoach = false
                guard self.game.position == position else { return }
                if let verdict, verdict.shouldHold {
                    self.heldMove = (move, verdict)
                    self.coachAnnotations = verdict.annotations
                    self.refreshMarks()
                } else {
                    self.heldMove = nil
                    self.lastCoachVerdict = verdict
                    self.coachAnnotations = verdict?.annotations ?? []
                    self.commit(move)
                }
            }
        }
    }

    private func evaluateQuietAfterCommit(_ move: Move, before position: Position, history: [UInt64]) {
        coachStop.raise()
        let stop = StopFlag()
        coachStop = stop
        let engine = coachEngine
        Task.detached(priority: .utility) { [weak self] in
            let verdict = engine.evaluate(move: move, in: position, history: history, mode: .quiet, stop: stop)
            await MainActor.run { [weak self] in
                guard let self, !stop.isRaised, self.assistancePolicy.allowsCoach else { return }
                self.lastCoachVerdict = verdict
                self.coachAnnotations = verdict?.annotations ?? []
                self.refreshMarks()
            }
        }
    }

    public func tryAnotherMove() {
        heldMove = nil
        coachAnnotations = []
        clearSelection()
        refreshMarks()
    }

    public func showHeldMoveWhy() {
        guard let held = heldMove else { return }
        var anns = held.verdict.annotations
        if let ref = held.verdict.refutationMove {
            anns.append(BoardAnnotation(from: ref.from, to: ref.to, kind: .riskyMove, badge: "!"))
        }
        coachAnnotations = anns
        refreshMarks()
    }

    public func playHeldMoveAnyway() {
        guard let held = heldMove else { return }
        heldMove = nil
        lastCoachVerdict = held.verdict
        coachAnnotations = []
        commit(held.move)
    }

    public func startHintLadder() {
        guard assistancePolicy.allowsHints, let h = hint else { return }
        activeHintLadder = h.ladder(in: game.position)
        hintLadderStep = 1
    }

    public func advanceHintLadder() {
        guard let ladder = activeHintLadder else { return }
        hintLadderStep = min(3, hintLadderStep + 1)
        if hintLadderStep == 2 {
            coachAnnotations = [BoardAnnotation(from: ladder.step2PieceSquare, to: ladder.step2PieceSquare, kind: .keyPiece)]
            refreshMarks()
        } else if hintLadderStep == 3 {
            coachAnnotations = [BoardAnnotation(from: ladder.step3Move.from, to: ladder.step3Move.to, kind: .suggestedMove)]
            refreshMarks()
        }
    }

    public func clearHintLadder() {
        activeHintLadder = nil
        hintLadderStep = 0
        coachAnnotations = []
        refreshMarks()
    }

    public func selectProfile(_ id: UUID) {
        try? profiles.selectActive(id)
        activeProfile = profiles.activeProfile
    }

    public func addProfile(nickname: String, avatar: String, isLearner: Bool) throws {
        _ = try profiles.addProfile(nickname: nickname, avatar: avatar, isLearner: isLearner)
        activeProfile = profiles.activeProfile
    }

    public func recordPuzzleSolved(_ puzzle: ChessPuzzle) {
        profiles.recordPuzzleSolved(profileID: activeProfile.id, puzzle: puzzle)
        activeProfile = profiles.activeProfile
    }

    public func saveTurningPointAsPuzzle(_ tp: ReviewTurningPoint, from game: Game, title: String) {
        guard tp.ply >= 1, tp.ply <= game.moves.count else { return }
        let pos = game.positions[tp.ply - 1]
        let bestUCI = tp.bestSAN.flatMap { pos.move(san: $0)?.uci } ?? game.moves[tp.ply - 1].move.uci
        let fromSq = pos.move(uci: bestUCI).map { Squares.name($0.from) } ?? "e2"
        let sideWord = pos.sideToMove == .white ? "White" : "Black"
        let puzzle = ChessPuzzle(
            id: "personal-\(UUID().uuidString.prefix(8))",
            title: "Move \(tp.moveNumber) · \(title)",
            prompt: "\(sideWord) to move — find a stronger move than \(tp.playedSAN).",
            source: title,
            fen: pos.fen,
            solutionUCI: [bestUCI],
            difficulty: .club,
            theme: .personalMistake,
            hint1: tp.summary,
            hint2Square: fromSq,
            hint3Reason: tp.summary,
            isPersonal: true
        )
        try? puzzles.save(puzzle)
    }

    /// The Sparring opponent for this computer game, or nil when the computer plays as Classic.
    public var activeSparringOpponent: SparringOpponent? {
        guard opponent == .computer, SparringFeature.isEnabled(settings.values.sparring) else { return nil }
        return sparringOpponent
    }

    public func acceptAdaptiveSuggestion() {
        guard SparringFeature.isAvailable, let suggestion = activeProfile.adaptiveSuggestion else { return }
        profiles.applySparringLevel(profileID: activeProfile.id, level: suggestion.suggestedLevel)
        settings.values.sparring.level = suggestion.suggestedLevel
        activeProfile = profiles.activeProfile
    }
}
