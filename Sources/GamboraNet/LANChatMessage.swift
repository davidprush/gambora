import Foundation

/// Things both Macs can say they understand in their hello. The protocol version stays 2, so 1.0 and 1.1 still play.
public enum LANFeature {
    public static let chat = "chat"
    /// The app keeps the locked match rules and adds the increment. Came with 1.3.
    public static let rules = "rules"
    /// Friendly voice-free emotes negotiated between 1.5+ peers. Older peers never receive them.
    public static let emotes = "emotes"
    static let all = [chat, rules, emotes]
}

/// One message of the match. It lives in memory only.
public struct LANChatEntry: Identifiable, Equatable, Sendable {
    public enum Delivery: Sendable { case queued, sent, delivered }

    public let id: UUID
    public let isMine: Bool
    public let text: String
    /// When this Mac wrote or received it. The clock of the other Mac may be wrong.
    public let time: Date
    public var delivery: Delivery

    public init(id: UUID = UUID(), isMine: Bool, text: String, time: Date, delivery: Delivery = .delivered) {
        self.id = id
        self.isMine = isMine
        self.text = text
        self.time = time
        self.delivery = delivery
    }
}

/// Why a message was not taken.
public enum LANChatRefusal: Error, Equatable, Sendable {
    case empty, tooLong, tooFast, queueFull, unsupported, offline

    public var message: String {
        switch self {
        case .empty: return "Write something first."
        case .tooLong: return "A message can have up to \(LANChatRules.characters) characters."
        case .tooFast: return "That was quick. Wait a few seconds."
        case .queueFull: return "Too many messages are waiting for the connection."
        case .unsupported: return "Chat needs Gambora 1.2.0 on both Macs."
        case .offline: return "The match is over, so chat is closed."
        }
    }
}

public enum LANChatRules {
    public static let characters = 500
    /// A single character can be built from any number of parts, so the bytes are limited too.
    static let bytes = 4_000
    /// Messages one player may write within the window.
    public static let burst = 5
    public static let window = 10.0
    /// Messages that wait while the connection is down.
    public static let queue = 20
    /// More than a full queue and a burst can never come from a fair peer.
    static let flood = 40
    static let history = 500

    /// Plain text on one line, without control characters and without marks that reverse the reading direction.
    public static func clean(_ text: String) -> Result<String, LANChatRefusal> {
        guard text.utf8.count <= bytes * 4 else { return .failure(.tooLong) }
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace { kept.append(" ") } else if scalar.properties.generalCategory != .control, !scalar.properties.isBidiControl { kept.append(scalar) }
        }
        let plain = String(kept).trimmingCharacters(in: .whitespaces)
        if plain.isEmpty { return .failure(.empty) }
        return plain.count <= characters && plain.utf8.count <= bytes ? .success(plain) : .failure(.tooLong)
    }
}

/// The chat of one match. It has no sockets and never touches the game, so every path can be tested directly.
public struct LANChatLog: Equatable, Sendable {
    public private(set) var entries: [LANChatEntry] = []
    /// The other Mac has said in this match that it understands chat.
    public private(set) var peerSupportsChat = false
    /// It has said so on the present connection, so messages may be sent now.
    public private(set) var isLinked = false
    private var written: [Date] = []
    private var heard: [Date] = []
    private var seen: Set<UUID> = []

    public init() {}

    public var queued: [LANChatEntry] { entries.filter { $0.isMine && $0.delivery == .queued } }

    /// Reads the hello of the other Mac. Returns the messages that waited for it, in order.
    mutating func greeted(_ features: [String]?) -> [LANMessage] {
        peerSupportsChat = features?.contains(LANFeature.chat) == true
        isLinked = peerSupportsChat
        guard isLinked else { return [] }
        return entries.indices.filter { entries[$0].isMine && entries[$0].delivery == .queued }.map { index in
            entries[index].delivery = .sent
            return LANChatLog.message(entries[index])
        }
    }

    /// Whatever has not been confirmed waits for the next connection. The other Mac knows repeats by their id.
    mutating func unlinked() {
        isLinked = false
        for index in entries.indices where entries[index].delivery == .sent { entries[index].delivery = .queued }
    }

    mutating func write(_ text: String, now: Date = Date()) -> Result<[LANMessage], LANChatRefusal> {
        guard peerSupportsChat else { return .failure(.unsupported) }
        let plain: String
        switch LANChatRules.clean(text) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let value): plain = value
        }
        guard LANChatLog.allow(&written, now, LANChatRules.burst) else { return .failure(.tooFast) }
        guard isLinked || queued.count < LANChatRules.queue else {
            written.removeLast()
            return .failure(.queueFull)
        }
        let entry = LANChatEntry(isMine: true, text: plain, time: now, delivery: isLinked ? .sent : .queued)
        add(entry)
        return .success(isLinked ? [LANChatLog.message(entry)] : [])
    }

    /// Takes a chat frame. Anything that breaks the rules is left out, and the match goes on.
    mutating func handle(_ message: LANMessage, now: Date = Date()) -> (replies: [LANMessage], added: LANChatEntry?) {
        guard isLinked else { return ([], nil) }
        switch message {
        case .chat(let id, let text, _):
            if seen.contains(id) { return ([.chatAck(id: id)], nil) }
            guard LANChatLog.allow(&heard, now, LANChatRules.flood), case .success(let plain) = LANChatRules.clean(text) else { return ([], nil) }
            seen.insert(id)
            let entry = LANChatEntry(id: id, isMine: false, text: plain, time: now)
            add(entry)
            return ([.chatAck(id: id)], entry)
        case .chatAck(let id):
            if let index = entries.firstIndex(where: { $0.id == id && $0.isMine }) { entries[index].delivery = .delivered }
            return ([], nil)
        default: return ([], nil)
        }
    }

    /// Empties the log on this Mac. Messages that still wait for the connection stay.
    mutating func clear() { entries = queued }

    private mutating func add(_ entry: LANChatEntry) {
        entries.append(entry)
        if entries.count > LANChatRules.history { entries.removeFirst(entries.count - LANChatRules.history) }
    }

    private static func message(_ entry: LANChatEntry) -> LANMessage { .chat(id: entry.id, text: entry.text, sentAt: entry.time.timeIntervalSince1970) }

    private static func allow(_ times: inout [Date], _ now: Date, _ limit: Int) -> Bool {
        times.removeAll { now.timeIntervalSince($0) >= LANChatRules.window }
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }
}
