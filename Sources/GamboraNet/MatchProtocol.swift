import Foundation
import GamboraCore

/// Everything needed to rebuild a match on either Mac.
public struct MatchSnapshot: Codable, Equatable, Sendable {
    public var matchID: UUID
    public var hostSide: Side
    /// Starting minutes per side; nil for an untimed match.
    public var minutes: Int?
    public var startFEN: String
    public var moves: [String]
    /// Rises with every accepted undo. The higher revision wins when two Macs disagree.
    public var revision: Int
    public var outcome: GameOutcome?
    public var whiteClock: Double?
    public var blackClock: Double?
    /// Came with 1.3. Older apps leave it out and ignore it.
    public var statedRules: MatchRules?

    /// A match of an older version has no locked rules and allows everything.
    public var rules: MatchRules { statedRules ?? .open(minutes: minutes) }

    private enum CodingKeys: String, CodingKey {
        case matchID, hostSide, minutes, startFEN, moves, revision, outcome, whiteClock, blackClock
        case statedRules = "rules"
    }
}

public enum LANMessage: Codable, Equatable, Sendable {
    /// features came with 1.2. Older apps leave it out and ignore it.
    case hello(version: Int, name: String, snapshot: MatchSnapshot?, features: [String]? = nil)
    case sync(MatchSnapshot)
    /// key is the position hash after the move, in hex, so both boards are proven equal at every ply.
    case move(ply: Int, uci: String, key: String, revision: Int, clock: Double?)
    case undoRequest(ply: Int, count: Int)
    case undoReply(accepted: Bool, ply: Int, count: Int)
    case drawOffer
    case drawReply(accepted: Bool)
    case resign
    case flag(Side)
    case ping(Double)
    case pong(Double)
    case bye
    /// Only for a peer whose hello lists the chat feature: an older app drops the connection on a message it does not know.
    case chat(id: UUID, text: String, sentAt: Double)
    case chatAck(id: UUID)
    /// Only for a peer whose hello lists the emotes feature (1.5+).
    case emote(id: UUID, kind: String, sentAt: Double)
}

/// Length-prefixed JSON frames.
public enum Framing {
    public static let limit = 1 << 20

    public static func encode(_ message: LANMessage) throws -> Data {
        let body = try JSONEncoder().encode(message)
        var length = UInt32(body.count).bigEndian
        return Data(bytes: &length, count: 4) + body
    }

    /// Returns the body length, or nil when the header is not acceptable.
    public static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let value = header.reduce(0) { $0 << 8 | Int($1) }
        return (1...limit).contains(value) ? value : nil
    }
}

/// The match rules both Macs run. It has no sockets, so every path can be tested directly.
public struct MatchEngine: Sendable {
    public static let version = 2

    public enum Role: String, Sendable { case host, guest }

    public enum Event: Equatable, Sendable {
        case started, synced, opponentMoved(Move), undoRequested(Int), undone(Int), undoDeclined
        case drawOffered, drawDeclined, ended, latency(Double), opponentLeft, incompatible
        /// The other Mac sent a copy of the match that breaks its locked rules. It was ignored.
        case tamperingRefused
    }

    public let role: Role
    public let name: String
    public private(set) var opponentName: String?
    public private(set) var game: Game
    public private(set) var matchID: UUID
    public private(set) var hostSide: Side
    /// Fixed when the match is made. A guest takes them once, with the first copy from the host.
    public private(set) var rules: MatchRules
    /// False when the other Mac runs a version before 1.3. It cannot lock its hints and evaluation, or add an increment.
    public private(set) var peerKeepsRules = true
    public private(set) var revision = 0
    public private(set) var isReady = false
    public private(set) var pendingUndo: (ply: Int, count: Int)?
    public private(set) var sentUndo: (ply: Int, count: Int)?
    public private(set) var hasDrawOffer = false
    private var sentDrawOffer = false
    /// Remaining seconds, white then black. The app writes the running values here.
    public var clocks: (white: Double, black: Double)?

    public init(host name: String, side: Side, rules: MatchRules, start: Position = .start) {
        role = .host
        self.name = name
        hostSide = side
        self.rules = rules
        matchID = UUID()
        game = Game(start: start)
        clocks = rules.minutes.map { (Double($0 * 60), Double($0 * 60)) }
    }

    public init(guest name: String) {
        role = .guest
        self.name = name
        hostSide = .white
        rules = .standard
        matchID = UUID()
        game = Game()
    }

    public var minutes: Int? { rules.minutes }

    /// Seconds a side gets after its move. Both sides get none when one of the two apps cannot add them.
    public var increment: Int { peerKeepsRules && rules.minutes != nil ? rules.incrementSeconds : 0 }

    /// The host plays the chosen colour and the guest gets the other one. Each board faces its own side.
    public var localSide: Side { role == .host ? hostSide : hostSide.other }
    public var isLocalTurn: Bool { isReady && !game.isOver && game.position.sideToMove == localSide }

    public var snapshot: MatchSnapshot {
        MatchSnapshot(matchID: matchID, hostSide: hostSide, minutes: minutes, startFEN: game.start.fen, moves: game.moves.map(\.move.uci),
                      revision: revision, outcome: game.outcome, whiteClock: clocks?.white, blackClock: clocks?.black, statedRules: rules)
    }

    /// First message on every new connection, including reconnects.
    public func greeting() -> LANMessage {
        .hello(version: MatchEngine.version, name: name, snapshot: role == .host || isReady ? snapshot : nil, features: LANFeature.all)
    }

    // MARK: Local actions

    public mutating func playLocal(_ move: Move) -> LANMessage? {
        guard isLocalTurn, game.play(move) else { return nil }
        pendingUndo = nil
        sentUndo = nil
        hasDrawOffer = false
        let gain = Double(increment)
        if localSide == .white { clocks?.white += gain } else { clocks?.black += gain }
        let clock = clocks.map { localSide == .white ? $0.white : $0.black }
        return .move(ply: game.moves.count, uci: move.uci, key: MatchEngine.hex(game.position.key), revision: revision, clock: clock)
    }

    /// Asks to take back the local player's last move, together with any reply to it.
    public mutating func requestUndo() -> LANMessage? {
        guard rules.allowTakebacks, isReady, sentUndo == nil, let last = game.moves.last else { return nil }
        let count = last.piece.side == localSide ? 1 : 2
        guard game.moves.count >= count else { return nil }
        sentUndo = (game.moves.count, count)
        return .undoRequest(ply: game.moves.count, count: count)
    }

    public mutating func answerUndo(accept: Bool) -> LANMessage? {
        guard let request = pendingUndo else { return nil }
        pendingUndo = nil
        let valid = accept && rules.allowTakebacks && request.ply == game.moves.count
        if valid { applyUndo(request.count) }
        return .undoReply(accepted: valid, ply: request.ply, count: request.count)
    }

    public mutating func offerDraw() -> LANMessage? {
        guard isReady, !game.isOver, !sentDrawOffer else { return nil }
        sentDrawOffer = true
        return .drawOffer
    }

    public mutating func answerDraw(accept: Bool) -> LANMessage? {
        guard hasDrawOffer else { return nil }
        hasDrawOffer = false
        if accept { game.finish(.agreement) }
        return .drawReply(accepted: accept)
    }

    public mutating func resign() -> LANMessage? {
        guard isReady, !game.isOver else { return nil }
        game.finish(.resignation, loser: localSide)
        return .resign
    }

    /// Each Mac is the judge of its own clock, so only the local player can lose on time here.
    public mutating func flagLocal() -> LANMessage? {
        guard isReady, !game.isOver else { return nil }
        game.finish(.timeout, loser: localSide)
        return .flag(localSide)
    }

    // MARK: Remote messages

    /// Applies one message and returns what to send back and what happened.
    public mutating func handle(_ message: LANMessage, now: Double = Date().timeIntervalSince1970) -> (replies: [LANMessage], events: [Event]) {
        switch message {
        case .hello(let version, let peer, let theirs, let features):
            guard version == MatchEngine.version else { return ([.bye], [.incompatible]) }
            opponentName = String(peer.prefix(40))
            let first = !isReady
            if role == .guest {
                guard let theirs else { return ([], []) }
                if first {
                    guard adopt(theirs) else { return ([.bye], [.incompatible]) }
                    isReady = true
                    return ([.sync(snapshot)], [.started])
                }
                return ([.sync(snapshot)], merge(theirs) == .refused ? [.synced, .tamperingRefused] : [.synced])
            }
            // Decided once, so a later hello cannot switch the increment off.
            if first { peerKeepsRules = features?.contains(LANFeature.rules) == true }
            let result = theirs.map { $0.matchID == matchID ? merge($0) : .same } ?? .same
            isReady = true
            return ([.sync(snapshot)], [first ? .started : .synced] + (result == .refused ? [.tamperingRefused] : []))

        case .sync(let theirs):
            guard isReady, theirs.matchID == matchID else { return ([], []) }
            switch merge(theirs) {
            case .taken: return ([], [.synced])
            case .same: return ([], [])
            case .refused: return ([], [.tamperingRefused])
            }

        case .move(let ply, let uci, let key, let theirRevision, let clock):
            guard isReady else { return ([], []) }
            // A repeated delivery after a reconnect is harmless.
            if theirRevision == revision, ply <= game.moves.count, ply > 0, game.moves[ply - 1].move.uci == uci { return ([], []) }
            guard theirRevision == revision, ply == game.moves.count + 1, game.position.sideToMove != localSide,
                  let move = game.position.move(uci: uci), MatchEngine.hex(game.position.making(move).key) == key, game.play(move) else {
                return ([.sync(snapshot)], [])
            }
            pendingUndo = nil
            sentUndo = nil
            hasDrawOffer = false
            sentDrawOffer = false
            setOpponentClock(clock)
            return ([], game.isOver ? [.opponentMoved(move), .ended] : [.opponentMoved(move)])

        case .undoRequest(let ply, let count):
            let expected = game.moves.last?.piece.side == localSide ? 2 : 1
            guard rules.allowTakebacks, isReady, ply == game.moves.count, count == expected, count <= ply else {
                return ([.undoReply(accepted: false, ply: ply, count: count)], [])
            }
            pendingUndo = (ply, count)
            return ([], [.undoRequested(count)])

        case .undoReply(let accepted, let ply, let count):
            guard let sent = sentUndo, sent.ply == ply, sent.count == count else { return ([], []) }
            sentUndo = nil
            guard accepted else { return ([], [.undoDeclined]) }
            guard ply == game.moves.count else { return ([.sync(snapshot)], []) }
            applyUndo(count)
            return ([], [.undone(count)])

        case .drawOffer:
            guard isReady, !game.isOver else { return ([], []) }
            hasDrawOffer = true
            return ([], [.drawOffered])

        case .drawReply(let accepted):
            guard sentDrawOffer else { return ([], []) }
            sentDrawOffer = false
            guard accepted, !game.isOver else { return ([], [.drawDeclined]) }
            game.finish(.agreement)
            return ([], [.ended])

        case .resign:
            guard isReady, !game.isOver else { return ([], []) }
            game.finish(.resignation, loser: localSide.other)
            return ([], [.ended])

        case .flag(let side):
            guard isReady, !game.isOver, side == localSide.other else { return ([], []) }
            game.finish(.timeout, loser: side)
            return ([], [.ended])

        case .ping(let stamp): return ([.pong(stamp)], [])
        case .pong(let stamp): return ([], [.latency(max(0, now - stamp) * 1000)])
        case .bye: return ([], [.opponentLeft])
        // LANChatLog takes these. They never touch the game.
        case .chat, .chatAck, .emote: return ([], [])
        }
    }

    private mutating func applyUndo(_ count: Int) {
        game.undo(count: count)
        revision += 1
        hasDrawOffer = false
        sentDrawOffer = false
    }

    private static func rebuild(_ snapshot: MatchSnapshot) -> Game? {
        guard let start = Position(fen: snapshot.startFEN), snapshot.moves.count < 2_000 else { return nil }
        var game = Game(start: start)
        for uci in snapshot.moves { guard game.play(uci: uci) else { return nil } }
        if game.outcome == nil, let outcome = snapshot.outcome { game.finish(outcome.reason, loser: outcome.winner?.other) }
        return game
    }

    /// Takes the match of the host, with its rules. That happens once: a running match keeps the rules it started with.
    private mutating func adopt(_ theirs: MatchSnapshot) -> Bool {
        guard !isReady, theirs.rules.isValid, theirs.minutes == theirs.rules.minutes, theirs.rules.allowTakebacks || theirs.revision == 0,
              let rebuilt = MatchEngine.rebuild(theirs) else { return false }
        game = rebuilt
        matchID = theirs.matchID
        hostSide = theirs.hostSide
        rules = theirs.rules
        peerKeepsRules = theirs.statedRules != nil
        revision = theirs.revision
        clocks = rules.minutes.map { minutes in
            let full = Double(minutes * 60)
            return (max(0, theirs.whiteClock ?? full), max(0, theirs.blackClock ?? full))
        }
        pendingUndo = nil
        sentUndo = nil
        return true
    }

    private enum Merge { case taken, same, refused }

    /// Whether a copy of the match keeps to what was agreed. Older versions do not know the rules and leave them out.
    private func agrees(_ theirs: MatchSnapshot) -> Bool {
        guard theirs.matchID == matchID, theirs.minutes == rules.minutes, theirs.statedRules == nil ? !peerKeepsRules : theirs.statedRules == rules else { return false }
        // Only a takeback raises the revision.
        return rules.allowTakebacks || theirs.revision == revision
    }

    /// Each Mac measures its own time, so only the opponent's clock is taken over. Without takebacks it cannot hold more than was given out.
    private mutating func setOpponentClock(_ seconds: Double?) {
        guard let seconds, seconds.isFinite, clocks != nil else { return }
        let who = localSide.other, played = game.moves.count { $0.piece.side == who }
        let most = rules.allowTakebacks ? .infinity : Double((rules.minutes ?? 0) * 60 + increment * played)
        let held = min(max(0, seconds), most)
        if who == .white { clocks!.white = held } else { clocks!.black = held }
    }

    /// Takes the other copy when it is newer: a higher revision, or the same revision with more moves or a result.
    private mutating func merge(_ theirs: MatchSnapshot) -> Merge {
        guard agrees(theirs) else { return .refused }
        let mine = snapshot
        let newer = theirs.revision != mine.revision ? theirs.revision > mine.revision
            : theirs.moves.count != mine.moves.count ? theirs.moves.count > mine.moves.count
            : theirs.outcome != nil && mine.outcome == nil
        guard newer else { return .same }
        // Within one revision the longer game must extend ours; a rewritten past is refused.
        if theirs.revision == mine.revision, Array(theirs.moves.prefix(mine.moves.count)) != mine.moves { return .same }
        guard theirs.hostSide == hostSide, let rebuilt = MatchEngine.rebuild(theirs) else { return .same }
        game = rebuilt
        revision = theirs.revision
        pendingUndo = nil
        sentUndo = nil
        setOpponentClock(localSide == .white ? theirs.blackClock : theirs.whiteClock)
        return .taken
    }

    static func hex(_ key: UInt64) -> String { String(key, radix: 16) }
}
