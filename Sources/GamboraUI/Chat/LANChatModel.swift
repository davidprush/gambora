import Combine
import Foundation
import GamboraNet

/// What the chat panel shows. The messages belong to the session and end with it.
@MainActor
public final class LANChatModel: ObservableObject {
    private let session: LANSession
    @Published public private(set) var entries: [LANChatEntry] = []
    /// Messages that arrived while the panel was shaded, minimized, hidden or on another page.
    @Published public private(set) var unread = 0
    @Published public var isMuted = false
    @Published public var draft = "" { didSet { if draft != oldValue { refusal = nil } } }
    @Published public private(set) var refusal: LANChatRefusal?
    @Published public private(set) var peerSupportsChat = false
    /// Tells whether the player can see the messages now.
    var isOnScreen: () -> Bool = { false }
    /// Called for a message that may make a sound.
    var onArrival: () -> Void = {}

    init(session: LANSession) {
        self.session = session
        session.onChat = { [weak self] _ in self?.arrived() }
    }

    private func arrived() {
        update()
        if !isOnScreen() { unread += 1 }
        if !isMuted { onArrival() }
    }

    /// Takes over the state of the session.
    func update() {
        if entries != session.chat.entries { entries = session.chat.entries }
        if peerSupportsChat != session.chat.peerSupportsChat { peerSupportsChat = session.chat.peerSupportsChat }
    }

    public func send() {
        refusal = session.sendChat(draft)
        if refusal == nil { draft = "" } else if refusal == .empty { refusal = nil }
        update()
    }

    public func markRead() { if unread != 0 { unread = 0 } }

    /// Empties the chat on this Mac.
    public func clear() {
        session.clearChat()
        unread = 0
        update()
    }

    /// A new match starts with nothing from the last one.
    func reset() {
        entries = []
        unread = 0
        isMuted = false
        draft = ""
        refusal = nil
        peerSupportsChat = false
        update()
    }

    /// Puts a chat on show, for window pictures.
    public func stage(_ entries: [LANChatEntry], unread: Int = 0, draft: String = "") {
        peerSupportsChat = true
        self.entries = entries
        self.unread = unread
        self.draft = draft
    }
}
