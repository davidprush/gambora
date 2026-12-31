import Foundation
import GamboraCore
import Network
import dnssd

public struct NearbyMatch: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Colour the guest will play, when the host announced it.
    public let guestSide: Side?
    /// Locked rules of the match. Missing when the host runs a version before 1.3.
    public let rules: MatchRules?
    public let endpoint: NWEndpoint
    /// Missing when the host runs a version this one cannot play with.
    public let salt: MatchSalt?
}

/// Why matches cannot be found or offered right now.
public enum NetworkProblem: Equatable, Sendable {
    /// The player said no to local network access.
    case denied
    /// Nothing comes back from the network, most often because macOS still asks the player for permission.
    case unanswered
    case other(String)

    /// The answer is a switch in System Settings.
    public var needsAccess: Bool { self == .denied || self == .unanswered }
}

/// One LAN match over Bonjour and TLS with a pre-shared key. All work happens on the main queue.
@MainActor
public final class LANSession {
    public enum State: Equatable, Sendable {
        case idle, hosting, joining, connected, reconnecting, failed(String)
    }

    public static let serviceType = "_gambora._tcp"

    public private(set) var state: State = .idle { didSet { if state != oldValue { onChange?() } } }
    public private(set) var engine: MatchEngine?
    public private(set) var code: MatchCode?
    public private(set) var nearby: [NearbyMatch] = [] { didSet { if nearby != oldValue { onChange?() } } }
    public private(set) var isBrowsing = false
    /// Set while macOS keeps the app off the local network, or the network is down.
    public private(set) var problem: NetworkProblem? { didSet { if problem != oldValue { onChange?() } } }
    /// True once nearby Macs can see the hosted match.
    public private(set) var isAdvertised = false { didSet { if isAdvertised != oldValue { onChange?() } } }
    /// Salt of the hosted match.
    public private(set) var salt: MatchSalt?
    /// Wrong codes tried against the hosted match since its code last changed.
    public private(set) var wrongAttempts = 0
    /// Rises each time the code is replaced because of wrong attempts.
    public private(set) var codeChanges = 0
    /// When the wait for a lost opponent ends.
    public private(set) var reconnectDeadline: Date?
    /// Round trip time in milliseconds.
    public private(set) var latency: Double?
    /// Port of the running listener, once it is ready.
    public private(set) var port: UInt16?

    public var onChange: (() -> Void)?
    public var onEvent: ((MatchEngine.Event) -> Void)?
    /// Called for every message from the other player.
    public var onChat: ((LANChatEntry) -> Void)?
    /// Chat of the running match. It is gone when the match is.
    public private(set) var chat = LANChatLog()

    /// Seconds a join attempt may take once the network answers, and how long both Macs wait for a lost connection.
    public var joinTimeout = 6.0
    public var reconnectWindow = 90.0
    /// Reconnect window for remote Tailscale matches (default 90 s; host may extend to 180 s per D4).
    public var remoteReconnectWindow = 90.0
    /// Seconds without any sign of life before the connection counts as lost (LAN route).
    public var silenceLimit = 8.0
    /// Longer silence limit for remote Tailscale routes (default 15 s) to tolerate relay jitter.
    public var remoteSilenceLimit = 15.0

    /// Active transport (local Bonjour or direct Tailscale).
    public private(set) var transport: ConnectionTransport = .localBonjour { didSet { if transport != oldValue { onChange?() } } }
    /// Display-only connection quality label derived from ping/pong round-trip time.
    public private(set) var connectionQuality: ConnectionQuality? { didSet { if connectionQuality != oldValue { onChange?() } } }
    /// Ordered route fallback state when joining over Tailscale.
    public private(set) var routePlanner: RemoteRoutePlanner? { didSet { if routePlanner != oldValue { onChange?() } } }
    /// Incoming or outgoing remote peer awaiting explicit user approval.
    public private(set) var pendingPeerRequest: PendingPeerRequest? { didSet { if pendingPeerRequest != oldValue { onChange?() } } }
    /// Passive Tailscale availability on this Mac. Never installs or starts Tailscale.
    public private(set) var tailscaleAvailability: TailscaleAvailability = TailscaleAvailability.detectPassively()
    /// Approved remote peers store (separate local file in app; in-memory in tests).
    public var approvedPeers: ApprovedPeerStore = .inMemory()
    /// Whether remote peers require explicit approval in addition to the TLS-PSK match code.
    public var requireRemoteApproval = true
    /// Test hook: enforce peer approval even on 127.0.0.1 loopback connections.
    public var requireApprovalForLoopback = false
    /// Test hook: overrides route timeouts (seconds) so fallback and failure tests finish quickly.
    public var remoteJoinTimeoutOverride: TimeInterval? = nil
    /// Test/host hook: bind the listener strictly to 127.0.0.1.
    public var bindLoopbackOnly = false
    /// Negotiated voice-free emotes for the active match.
    public private(set) var emotes = LANEmoteTracker()
    public var onEmote: ((LANEmoteEvent) -> Void)?
    private var pendingPeerConnection: NWConnection?
    private var pendingOutboundJoin: (() -> Void)?
    private var pendingRouteFallback: (() -> Void)?
    private var activeDirectAddress: String?
    private var activePSKIdentity: String = "gambora"
    private var reconnectAttemptCount = 0

    /// Wrong codes a host accepts before it changes its code, or before it stops answering for a while during a match.
    public static let attemptLimit = 5
    static let lockoutSeconds = 30.0
    /// Callers that may be in their TLS handshake at the same time.
    static let pendingLimit = 3

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private struct Candidate: Hashable {
        let endpoint: NWEndpoint
        let salt: MatchSalt
        /// The rules the player saw before joining.
        var rules: MatchRules?
    }

    private var candidates: [Candidate] = []
    /// Hosts that refused the code. They are not asked again with the same one.
    private var refused: Set<Candidate> = []
    private var joinedEndpoint: NWEndpoint?
    private var attempting: Candidate?
    private let probe = NetworkProbe()
    /// Set once the network has proved that it can be used.
    private var isNetworkOpen = false
    /// Seconds the network has to answer before the page says that something is missing. It normally takes one.
    static let patience = 3.0
    private var isJoinClockRunning = false
    private var isSearching = false
    private var pending: [NWConnection] = []
    private var lockedUntil: Date?
    private var offer: (name: String, side: Side, advertise: Bool)?
    private let resolver = ServiceResolver()
    private var key = Data()
    private var generation = 0
    private var heartbeat: Timer?
    private var lastHeard = Date()

    public init() {}

    // MARK: Parameters

    static func parameters(key: Data, identityName: String = "gambora", extraKey: (key: Data, identity: String)? = nil, bindLoopbackOnly: Bool = false) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(identityName.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, identity as __DispatchData)
        if let extraKey {
            let s2 = extraKey.key.withUnsafeBytes { DispatchData(bytes: $0) }
            let id2 = Data(extraKey.identity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(options, s2 as __DispatchData, id2 as __DispatchData)
        }
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = !bindLoopbackOnly
        parameters.allowLocalEndpointReuse = true
        if bindLoopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        }
        return parameters
    }

    // MARK: Host

    /// Starts listening. The name is shown to nearby players, so it should not be a computer name. The code itself is never broadcast.
    /// The rules are fixed from here on, and nearby players see them before they join.
    /// Its salt is broadcast, because a guest needs it to make the same key.
    public func host(code: MatchCode = .random(), name: String, side: Side, rules: MatchRules = .standard, start: Position = .start, advertise: Bool = true) {
        leave()
        problem = nil
        engine = MatchEngine(host: name, side: side, rules: rules, start: start)
        offer = (name, side, advertise)
        codeChanges = 0
        listen(code: code)
    }

    private func listen(code: MatchCode) {
        guard let offer else { return }
        let salt = MatchSalt.random()
        self.code = code
        self.salt = salt
        key = code.preSharedKey(salt: salt)
        wrongAttempts = 0
        isAdvertised = false
        port = nil
        do {
            let directKey = code.preSharedKey(salt: .direct(for: code))
            let listener = try NWListener(using: LANSession.parameters(key: key, extraKey: (directKey, "gambora-direct"), bindLoopbackOnly: bindLoopbackOnly))
            if offer.advertise, let rules = engine?.rules {
                let record = NWTXTRecord(["v": String(MatchEngine.version), "guest": offer.side.other.name.lowercased(), "salt": salt.hex, "rules": rules.record])
                listener.service = NWListener.Service(name: String(offer.name.prefix(40)), type: LANSession.serviceType, txtRecord: record)
                listener.serviceRegistrationUpdateHandler = { [weak self, weak listener] change in
                    MainActor.assumeIsolated {
                        guard let self, let listener, self.listener === listener else { return }
                        if case .add = change {
                            self.isAdvertised = true
                            self.problem = nil
                        } else { self.isAdvertised = false }
                    }
                }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] newState in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    self.port = newState == .ready ? listener.port?.rawValue : self.port
                    self.hostStateChanged(newState)
                }
            }
            listener.newConnectionHandler = { [weak self] incoming in
                MainActor.assumeIsolated { self?.accept(incoming) }
            }
            self.listener = listener
            state = .hosting
            listener.start(queue: .main)
            if offer.advertise {
                // Without permission the listener still reports that it is ready, but the announcement is never confirmed.
                after(LANSession.patience) { session in
                    guard session.listener === listener, !session.isAdvertised, session.problem == nil else { return }
                    session.problem = .unanswered
                }
            }
        } catch {
            state = .failed("The match could not be opened. \(error.localizedDescription)")
        }
    }

    func hostStateChanged(_ newState: NWListener.State) {
        switch newState {
        case .ready:
            // Ready does not mean allowed, see NetworkProbe. The announcement tells.
            if offer?.advertise == false { isAdvertised = true }
            onChange?()
        case .waiting(let error): problem = LANSession.problem(error)
        case .failed(let error):
            let found = LANSession.problem(error)
            stopNetwork()
            if found == .denied { problem = found }
            state = .failed(found == .denied ? "The match could not be opened without local network access."
                : "The match could not be opened on this network. \(error.localizedDescription)")
        default: break
        }
    }

    static func problem(_ error: NWError) -> NetworkProblem {
        if case .dns(let code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { return .denied }
        if case .posix(let code) = error, code == .EPERM || code == .EACCES { return .denied }
        return .other(error.localizedDescription)
    }

    /// Counts a caller that failed the handshake because its code is wrong. Guessing is useless after a few tries:
    /// an open match gets a new code and salt, and a running match stops answering for a while.
    func noteWrongCode() {
        wrongAttempts += 1
        guard wrongAttempts >= LANSession.attemptLimit else { return }
        pending.forEach { $0.cancel() }
        pending = []
        if state == .hosting {
            listener?.cancel()
            listener = nil
            codeChanges += 1
            listen(code: .random())
        } else {
            wrongAttempts = 0
            lockedUntil = Date().addingTimeInterval(LANSession.lockoutSeconds)
        }
        onChange?()
    }

    /// True while new callers are turned away.
    var isLockedOut: Bool { lockedUntil.map { $0 > Date() } ?? false }

    private func forget(_ incoming: NWConnection) -> Bool {
        guard let index = pending.firstIndex(where: { $0 === incoming }) else { return false }
        pending.remove(at: index)
        return true
    }

    /// A new connection counts only after its TLS handshake, which proves the caller knows the code.
    private func accept(_ incoming: NWConnection) {
        guard pending.count < LANSession.pendingLimit, !isLockedOut else { return incoming.cancel() }
        lockedUntil = nil
        pending.append(incoming)
        after(5) { session in if session.forget(incoming) { incoming.cancel() } }
        incoming.stateUpdateHandler = { [weak self, weak incoming] newState in
            MainActor.assumeIsolated {
                guard let self, let incoming else { return }
                switch newState {
                case .ready:
                    guard self.forget(incoming) else { return incoming.cancel() }
                    self.wrongAttempts = 0
                    if self.connection != nil, self.state == .connected, Date().timeIntervalSince(self.lastHeard) < 5 {
                        incoming.cancel()
                        return
                    }
                    let peerAddr = LANSession.remoteAddress(of: incoming.endpoint)
                    let isRemote = LANSession.isRemotePeerAddress(peerAddr, includeLoopback: self.requireApprovalForLoopback)
                    if isRemote { self.transport = .tailscaleDirect; self.activeDirectAddress = peerAddr }
                    if self.requireRemoteApproval, isRemote, let peerAddr, !self.approvedPeers.isApproved(address: peerAddr) {
                        self.pendingPeerConnection?.cancel()
                        self.pendingPeerConnection = incoming
                        self.pendingPeerRequest = PendingPeerRequest(label: "Remote Mac", address: peerAddr)
                        return
                    }
                    self.attach(incoming)
                case .failed(let error), .waiting(let error):
                    if self.forget(incoming) {
                        incoming.cancel()
                        if case .tls = error { self.noteWrongCode() }
                    } else { self.dropped(incoming) }
                case .cancelled:
                    if !self.forget(incoming) { self.dropped(incoming) }
                default: break
                }
            }
        }
        incoming.start(queue: .main)
    }

    // MARK: Guest

    public func startBrowsing() {
        guard browser == nil, usesBrowser else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: LANSession.serviceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.updateNearby(results) }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] newState in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                self.browserStateChanged(newState)
            }
        }
        self.browser = browser
        isBrowsing = true
        browser.start(queue: .main)
        isNetworkOpen = false
        probe.ask { [weak self] error in self?.networkAnswered(error) }
        after(LANSession.patience) { session in
            guard session.browser === browser, !session.isNetworkOpen, session.problem == nil else { return }
            session.problem = .unanswered
        }
        onChange?()
    }

    /// The network can be used, or macOS said why not. Only then does the time for a join begin.
    func networkAnswered(_ error: DNSServiceErrorType?) {
        if let error {
            problem = LANSession.problem(.dns(error))
        } else {
            isNetworkOpen = true
            problem = nil
            startJoinClock()
        }
    }

    func browserStateChanged(_ newState: NWBrowser.State) {
        switch newState {
        case .waiting(let error): problem = LANSession.problem(error)
        case .failed(let error):
            problem = LANSession.problem(error)
            browser?.cancel()
            browser = nil
            isBrowsing = false
            onChange?()
        default: break
        }
    }

    /// Puts a network problem on show, for window pictures.
    public func stage(problem: NetworkProblem?) { self.problem = problem }

    /// Puts found matches on show, for window pictures. The network is not searched then.
    public func stage(nearby found: [(name: String, guestSide: Side, rules: MatchRules)]) {
        stopBrowsing()
        usesBrowser = false
        isBrowsing = true
        nearby = found.map {
            NearbyMatch(id: $0.name, name: $0.name, guestSide: $0.guestSide, rules: $0.rules,
                        endpoint: .service(name: $0.name, type: LANSession.serviceType, domain: "local.", interface: nil), salt: .random())
        }
    }

    /// Tests switch the real browser off and report its states themselves.
    var usesBrowser = true
    /// For tests: leaves the features out of the hello, as 1.0 and 1.1 do.
    var greetsLikeOlderVersions = false

    /// Looks again when the player comes back from System Settings.
    public func retryAfterDenial() { if problem == .denied { retryNetwork() } }

    /// Looks again after the player changed something in System Settings.
    public func retryNetwork() {
        if let code, let offer, let rules = engine?.rules, state != .connected, state != .reconnecting, state != .joining {
            host(code: code, name: offer.name, side: offer.side, rules: rules, advertise: offer.advertise)
        } else {
            stopBrowsing()
            problem = nil
            startBrowsing()
        }
    }

    public func stopBrowsing() {
        browser?.cancel()
        browser = nil
        probe.cancel()
        isNetworkOpen = false
        isBrowsing = false
        if engine?.role != .host { problem = nil }
        nearby = []
    }

    private func updateNearby(_ results: Set<NWBrowser.Result>) {
        if !results.isEmpty, !isNetworkOpen { networkAnswered(nil) }
        nearby = results.compactMap { result in
            guard case .service(let name, _, let domain, _) = result.endpoint else { return nil }
            var side: Side?, salt: MatchSalt?, rules: MatchRules?
            if case .bonjour(let record) = result.metadata {
                side = record["guest"] == "white" ? .white : record["guest"] == "black" ? .black : nil
                rules = record["rules"].flatMap { MatchRules(record: $0) }
                if record["v"] == String(MatchEngine.version) { salt = record["salt"].flatMap { MatchSalt($0) } }
            }
            return NearbyMatch(id: name + "." + domain, name: name, guestSide: side, rules: rules, endpoint: result.endpoint, salt: salt)
        }.sorted { $0.name < $1.name }
        if state == .joining, connection == nil, joinedEndpoint == nil {
            candidates = LANSession.candidates(nearby).filter { !refused.contains($0) }
            tryNext()
        }
    }

    private static func candidates(_ matches: [NearbyMatch]) -> [Candidate] {
        matches.compactMap { match in match.salt.map { Candidate(endpoint: match.endpoint, salt: $0, rules: match.rules) } }
    }

    /// Joins with a code. Without a match, every match found on the network is tried until one accepts the code.
    public func join(code: MatchCode, name: String, match: NearbyMatch? = nil) {
        if let match {
            guard let salt = match.salt else { return state = .failed("The other Mac runs a different Gambora version.") }
            join(code: code, name: name, endpoint: match.endpoint, salt: salt, rules: match.rules)
        } else { begin(code, name, LANSession.candidates(nearby), isSearching: true) }
    }

    func join(code: MatchCode, name: String, endpoint: NWEndpoint, salt: MatchSalt, rules: MatchRules? = nil) {
        begin(code, name, [Candidate(endpoint: endpoint, salt: salt, rules: rules)], isSearching: false)
    }

    private func begin(_ code: MatchCode, _ name: String, _ found: [Candidate], isSearching: Bool) {
        leave()
        self.code = code
        engine = MatchEngine(guest: name)
        candidates = found
        self.isSearching = isSearching
        state = .joining
        if isSearching {
            // A new search finds out whether the network can be used, and the join clock waits for that. While macOS asks
            // for permission nothing can be found, so that time does not count.
            stopBrowsing()
            startBrowsing()
        } else { startJoinClock() }
        tryNext()
    }

    private func startJoinClock() {
        guard state == .joining, !isJoinClockRunning, let code else { return }
        isJoinClockRunning = true
        let attempt = generation
        after(joinTimeout) { session in
            guard session.generation == attempt, session.state == .joining else { return }
            guard session.problem?.needsAccess != true else { return session.isJoinClockRunning = false }
            session.fail(session.refused.isEmpty
                ? "No match with code \(code) answered. Check the code and that both Macs are on the same network."
                : "The code \(code) is not right for the matches found here. Check it on the host Mac.")
        }
    }

    private func tryNext() {
        guard state == .joining, connection == nil else { return }
        if candidates.isEmpty {
            // The one chosen match refused the code, so waiting longer is pointless.
            if !isSearching, !refused.isEmpty { fail("That code is not right for this match. Check it on the host Mac.") }
            return
        }
        let next = candidates.removeFirst()
        // One silent host must not use up the whole join time.
        let attempt = generation, share = candidates.isEmpty ? joinTimeout : 2.5
        after(share) { session in
            guard session.generation == attempt, session.state == .joining, session.attempting == next else { return }
            session.connection?.cancel()
            session.connection = nil
            session.tryNext()
        }
        attempting = next
        key = code?.preSharedKey(salt: next.salt) ?? Data()
        open(next.endpoint)
    }

    /// Resolves the service again on every attempt, so a host that came back on another port is still found.
    private func open(_ endpoint: NWEndpoint) {
        let attempt = generation
        resolver.resolve(endpoint) { [weak self] target in
            guard let self, self.generation == attempt, self.connection == nil, (self.joinedEndpoint ?? self.attempting?.endpoint) == endpoint else { return }
            self.connect(to: target, service: endpoint)
        }
        if state == .reconnecting {
            after(4) { session in
                if session.generation == attempt, session.state == .reconnecting, session.connection == nil { session.scheduleReconnect() }
            }
        }
    }

    private func connect(to target: NWEndpoint, service endpoint: NWEndpoint) {
        let attempt = NWConnection(to: target, using: LANSession.parameters(key: key, identityName: activePSKIdentity))
        connection = attempt
        attempt.stateUpdateHandler = { [weak self, weak attempt] newState in
            MainActor.assumeIsolated {
                guard let self, let attempt else { return }
                switch newState {
                case .ready:
                    self.joinedEndpoint = endpoint
                    self.attach(attempt)
                case .waiting(let error), .failed(let error):
                    if self.state == .joining, self.connection === attempt, case .tls = error, let candidate = self.attempting {
                        self.refused.insert(candidate)
                    }
                    self.dropped(attempt)
                case .cancelled: self.dropped(attempt)
                default: break
                }
            }
        }
        attempt.start(queue: .main)
    }

    // MARK: Connection

    private func attach(_ connection: NWConnection) {
        if self.connection !== connection { self.connection?.cancel() }
        self.connection = connection
        reconnectDeadline = nil
        lastHeard = Date()
        receive(connection)
        if let greeting = engine?.greeting() {
            if greetsLikeOlderVersions, case .hello(let version, let name, var snapshot, _) = greeting {
                snapshot?.statedRules = nil
                send(.hello(version: version, name: name, snapshot: snapshot))
            } else { send(greeting) }
        }
        startHeartbeat()
    }

    private func dropped(_ connection: NWConnection) {
        guard self.connection === connection else { return }
        self.connection = nil
        connection.cancel()
        latency = nil
        chat.unlinked()
        guard let engine else { return }
        if engine.isReady, !engine.game.isOver {
            if reconnectDeadline == nil {
                let window = transport == .tailscaleDirect ? remoteReconnectWindow : reconnectWindow
                let deadline = Date().addingTimeInterval(window), attempt = generation
                reconnectDeadline = deadline
                reconnectAttemptCount = 0
                // Both Macs stop waiting at the end of the window, whoever has to call the other.
                after(window) { session in
                    guard session.generation == attempt, session.reconnectDeadline == deadline else { return }
                    session.fail("The connection was lost and the other Mac did not come back.")
                }
            }
            state = .reconnecting
            if engine.role == .guest { scheduleReconnect() }
        } else if engine.isReady {
            chat = LANChatLog()
            state = .idle
        } else if state == .joining {
            tryNext()
        }
    }

    private func scheduleReconnect() {
        let attempt = generation
        reconnectAttemptCount += 1
        let delay: Double = transport == .tailscaleDirect ? min(4.0, pow(2.0, Double(max(0, reconnectAttemptCount - 1)))) : 1.0
        after(delay) { session in
            guard session.generation == attempt, session.state == .reconnecting, session.connection == nil, let endpoint = session.joinedEndpoint else { return }
            session.open(endpoint)
        }
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            MainActor.assumeIsolated {
                guard let self, self.connection === connection else { return }
                guard let header, let length = Framing.length(header) else { return self.dropped(connection) }
                connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                    MainActor.assumeIsolated {
                        guard let self, self.connection === connection else { return }
                        guard let body, body.count == length, let message = try? JSONDecoder().decode(LANMessage.self, from: body) else {
                            return self.dropped(connection)
                        }
                        self.lastHeard = Date()
                        self.process(message)
                        if self.connection === connection { self.receive(connection) }
                    }
                }
            }
        }
    }

    private func process(_ message: LANMessage) {
        var waiting: [LANMessage] = []
        switch message {
        case .chat, .chatAck:
            let result = chat.handle(message)
            result.replies.forEach(send)
            if let entry = result.added { onChat?(entry) }
            onChange?()
            return
        case .emote(let id, let kind, let sentAt):
            if let emote = LANEmote(rawValue: kind),
               let ev = emotes.recordIncoming(emote, id: id, at: Date(timeIntervalSince1970: sentAt)) {
                onEmote?(ev)
                onChange?()
            }
            return
        case .hello(_, _, _, let features):
            waiting = chat.greeted(features)
            emotes.noteHello(features: features)
        default: break
        }
        guard var current = engine else { return }
        let result = current.handle(message)
        // The player chose this match for the rules it announced, so it has to start with them.
        if result.events.contains(.started), current.role == .guest, let seen = attempting?.rules, seen != current.rules {
            engine = current
            leave()
            state = .failed("The rules of this match are not the ones it announced, so it was not joined.")
            return
        }
        engine = current
        result.replies.forEach(send)
        for event in result.events {
            switch event {
            case .started, .synced: state = .connected
            case .latency(let value): latency = value; connectionQuality = ConnectionQuality.classify(latencyMs: value)
            case .opponentLeft:
                onEvent?(event)
                fail("The other player left the match.")
                return
            case .incompatible:
                onEvent?(event)
                fail("The other Mac runs a different Gambora version.")
                return
            default: break
            }
            onEvent?(event)
        }
        waiting.forEach(send)
        onChange?()
    }

    private func send(_ message: LANMessage) {
        guard let connection, let data = try? Framing.encode(message) else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func startHeartbeat() {
        heartbeat?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let connection = self.connection else { return }
                let limit = self.transport == .tailscaleDirect ? self.remoteSilenceLimit : self.silenceLimit
                if Date().timeIntervalSince(self.lastHeard) > limit { self.dropped(connection) } else { self.send(.ping(Date().timeIntervalSince1970)) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
        send(.ping(Date().timeIntervalSince1970))
    }

    // MARK: Match actions

    /// Runs an engine action and sends its message. Returns false when the action is not allowed now.
    @discardableResult
    private func act(_ body: (inout MatchEngine) -> LANMessage?) -> Bool {
        guard var current = engine, let message = body(&current) else { return false }
        engine = current
        send(message)
        onChange?()
        return true
    }

    @discardableResult public func play(_ move: Move) -> Bool { act { $0.playLocal(move) } }
    @discardableResult public func requestUndo() -> Bool { state == .connected && act { $0.requestUndo() } }
    @discardableResult public func answerUndo(accept: Bool) -> Bool { act { $0.answerUndo(accept: accept) } }
    @discardableResult public func offerDraw() -> Bool { state == .connected && act { $0.offerDraw() } }
    @discardableResult public func answerDraw(accept: Bool) -> Bool { act { $0.answerDraw(accept: accept) } }
    @discardableResult public func resign() -> Bool { act { $0.resign() } }
    @discardableResult public func flagLocal() -> Bool { act { $0.flagLocal() } }
    public func setClocks(white: Double, black: Double) { if engine?.clocks != nil { engine?.clocks = (white, black) } }

    /// Writes to the other player. While the connection is down the message waits. Returns why it was refused, if it was.
    @discardableResult
    public func sendChat(_ text: String) -> LANChatRefusal? {
        guard engine?.isReady == true, state == .connected || state == .reconnecting else { return .offline }
        switch chat.write(text) {
        case .failure(let refusal): return refusal
        case .success(let messages):
            messages.forEach(send)
            onChange?()
            return nil
        }
    }

    /// Empties the chat on this Mac only.
    public func clearChat() {
        chat.clear()
        onChange?()
    }

    /// Sends a friendly voice-free emote if both Macs support emotes and the rate limit allows it.
    @discardableResult
    public func sendEmote(_ emote: LANEmote) -> Bool {
        guard state == .connected, engine?.isReady == true,
              let ev = emotes.recordOutgoing(emote) else { return false }
        send(.emote(id: ev.id, kind: emote.rawValue, sentAt: ev.sentAt.timeIntervalSince1970))
        onEmote?(ev)
        onChange?()
        return true
    }

    /// Refreshes passive Tailscale interface availability without running commands or showing dialogs.
    public func refreshTailscaleAvailability() {
        tailscaleAvailability = TailscaleAvailability.detectPassively()
        onChange?()
    }

    /// Builds a plain-text remote invite (host:port + code + optional salt) for the running hosted match.
    public func remoteInvite(hostAddress: String) -> RemoteInvite? {
        guard let code, let port, case .success(let parsed) = RemoteEndpoint.parse(hostAddress) else { return nil }
        let ep = RemoteEndpoint(host: parsed.host, port: parsed.port ?? port)
        return RemoteInvite(endpoint: ep, code: code, salt: salt)
    }

    /// Returns a nearby Bonjour match only when it matches the requested Tailscale host short name or explicit peer label.
    public func matchingNearbyPeer(for endpoint: RemoteEndpoint, peerLabel: String?) -> NearbyMatch? {
        guard !endpoint.isLoopback else { return nil }
        let hostShort = endpoint.host.lowercased().split(separator: ".").first.map(String.init) ?? ""
        let labelNorm = peerLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return nearby.first { match in
            let matchNorm = match.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !labelNorm.isEmpty && matchNorm == labelNorm { return true }
            if !hostShort.isEmpty && (matchNorm == hostShort || matchNorm == endpoint.host.lowercased()) { return true }
            return false
        }
    }

    /// Joins a match over a direct Tailscale (or loopback) address with ordered fallback: matching Bonjour first, then MagicDNS name, then 100.x IP.
    public func joinDirect(endpoint: RemoteEndpoint, code: MatchCode, salt: MatchSalt? = nil, name: String, fallbackIP: RemoteEndpoint? = nil, peerLabel: String? = nil) {
        leave()
        problem = nil
        refreshTailscaleAvailability()

        let matchedLocal = matchingNearbyPeer(for: endpoint, peerLabel: peerLabel)
        let planner = RemoteRoutePlanner(
            bonjourMatchName: matchedLocal?.name,
            remoteName: endpoint,
            fallbackIP: fallbackIP,
            defaultPort: endpoint.port ?? fallbackIP?.port ?? 0
        )
        routePlanner = planner

        let isRemote = LANSession.isRemotePeerAddress(endpoint.host, includeLoopback: requireApprovalForLoopback)
        if requireRemoteApproval, isRemote, !approvedPeers.isApproved(address: endpoint.host) {
            pendingPeerRequest = PendingPeerRequest(label: peerLabel ?? "Remote Mac", address: endpoint.host)
            pendingOutboundJoin = { [weak self] in
                self?.startDirectJoin(endpoint: endpoint, code: code, salt: salt, name: name, fallbackIP: fallbackIP, matchedLocal: matchedLocal, planner: planner)
            }
            onChange?()
            return
        }

        startDirectJoin(endpoint: endpoint, code: code, salt: salt, name: name, fallbackIP: fallbackIP, matchedLocal: matchedLocal, planner: planner)
    }

    private func startDirectJoin(endpoint: RemoteEndpoint, code: MatchCode, salt: MatchSalt?, name: String, fallbackIP: RemoteEndpoint?, matchedLocal: NearbyMatch?, planner: RemoteRoutePlanner) {
        var activePlanner = planner
        activePlanner.begin()
        routePlanner = activePlanner

        if let localMatch = matchedLocal, localMatch.salt != nil, !endpoint.isLoopback {
            transport = .localBonjour
            activePSKIdentity = "gambora"
            join(code: code, name: name, match: localMatch)
            let bonjourGen = generation
            let bonjourTimeout = remoteJoinTimeoutOverride ?? (activePlanner.current?.timeout ?? 4.0)
            after(bonjourTimeout) { session in
                guard session.generation == bonjourGen, session.state == .joining else { return }
                var updated = session.routePlanner
                updated?.recordFailure("Bonjour timed out")
                session.routePlanner = updated
                session.connectDirectTailscale(endpoint: endpoint, code: code, salt: salt, name: name, fallbackIP: fallbackIP)
            }
            return
        }

        connectDirectTailscale(endpoint: endpoint, code: code, salt: salt, name: name, fallbackIP: fallbackIP)
    }

    private func connectDirectTailscale(endpoint: RemoteEndpoint, code: MatchCode, salt: MatchSalt?, name: String, fallbackIP: RemoteEndpoint?) {
        guard let portNum = endpoint.port ?? fallbackIP?.port, let nwPort = NWEndpoint.Port(rawValue: portNum) else {
            var updated = routePlanner
            updated?.recordFailure("Missing port")
            routePlanner = updated
            fail("Enter a port with the remote address (for example peer-mac.tailnet.ts.net:54321).")
            return
        }

        connection?.cancel()
        connection = nil
        generation &+= 1
        transport = .tailscaleDirect
        activeDirectAddress = endpoint.host
        self.code = code
        if let salt {
            self.salt = salt
            self.key = code.preSharedKey(salt: salt)
            self.activePSKIdentity = "gambora"
        } else {
            let directSalt = MatchSalt.direct(for: code)
            self.salt = directSalt
            self.key = code.preSharedKey(salt: directSalt)
            self.activePSKIdentity = "gambora-direct"
        }
        engine = MatchEngine(guest: name)
        state = .joining

        let nwEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(endpoint.host), port: nwPort)
        joinedEndpoint = nwEndpoint
        let attemptGen = generation
        let timeout = remoteJoinTimeoutOverride ?? (routePlanner?.current?.timeout ?? 8.0)
        after(timeout) { session in
            guard session.generation == attemptGen, session.state == .joining else { return }
            if let fb = fallbackIP, fb.host != endpoint.host, let fbPort = fb.port ?? endpoint.port, let nwFbPort = NWEndpoint.Port(rawValue: fbPort) {
                var updated = session.routePlanner
                updated?.recordFailure("Timed out")
                session.routePlanner = updated
                session.connection?.cancel()
                session.connection = nil
                session.generation &+= 1
                let fbGen = session.generation
                let fbEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(fb.host), port: nwFbPort)
                session.joinedEndpoint = fbEndpoint
                session.activeDirectAddress = fb.host
                let fbTimeout = session.remoteJoinTimeoutOverride ?? (session.routePlanner?.current?.timeout ?? 8.0)
                session.after(fbTimeout) { s2 in
                    guard s2.generation == fbGen, s2.state == .joining else { return }
                    var u2 = s2.routePlanner
                    u2?.recordFailure("Fallback timed out")
                    s2.routePlanner = u2
                    s2.fail("Could not reach \(endpoint.formatted) or fallback \(fb.formatted). Check the address, code, and that the host is open.")
                }
                session.connect(to: fbEndpoint, service: fbEndpoint)
            } else {
                var updated = session.routePlanner
                updated?.recordFailure("Timed out")
                session.routePlanner = updated
                session.fail(session.tailscaleAvailability == .available
                    ? "Could not reach \(endpoint.formatted). Check the address, code, and that the host is open."
                    : TailscaleAvailability.unavailableMessage)
            }
        }
        connect(to: nwEndpoint, service: nwEndpoint)
    }

    /// Approves the waiting incoming or outgoing remote peer and proceeds with the connection.
    public func approvePendingPeer(kind: PeerApprovalKind = .always, label: String? = nil) {
        guard let req = pendingPeerRequest else { return }
        approvedPeers.approve(label: label ?? req.label, address: req.address, kind: kind)
        pendingPeerRequest = nil
        if let incoming = pendingPeerConnection {
            pendingPeerConnection = nil
            attach(incoming)
        } else if let outbound = pendingOutboundJoin {
            pendingOutboundJoin = nil
        pendingRouteFallback = nil
            outbound()
        }
        onChange?()
    }

    /// Preview helper for GamboraRenderTool (no sockets).
    public func stagePendingPeerForPreview(label: String, address: String) {
        pendingPeerRequest = PendingPeerRequest(label: label, address: address)
    }

    /// Preview helper for GamboraRenderTool (no sockets).
    public func stageRemoteEmotePreview(latencyMs: Double) {
        transport = .tailscaleDirect
        latency = latencyMs
        connectionQuality = ConnectionQuality.classify(latencyMs: latencyMs)
        emotes.noteHello(features: LANFeature.all)
        state = .connected
    }

    /// Declines the waiting remote peer and closes any pending connection.
    public func declinePendingPeer() {
        pendingPeerRequest = nil
        pendingPeerConnection?.cancel()
        pendingPeerConnection = nil
        pendingOutboundJoin = nil
        onChange?()
    }

    static func remoteAddress(of endpoint: NWEndpoint) -> String? {
        if case .hostPort(let host, _) = endpoint {
            let raw = "\(host)"
            return raw.split(separator: "%").first.map(String.init) ?? raw
        }
        return nil
    }

    static func isRemotePeerAddress(_ address: String?, includeLoopback: Bool) -> Bool {
        guard let address, !address.isEmpty else { return false }
        if case .success(let ep) = RemoteEndpoint.parse(address) {
            if ep.isLoopback { return includeLoopback }
            return ep.isTailscaleIP || ep.isTailscaleName || (!address.hasPrefix("192.168.") && !address.hasPrefix("10.") && !address.hasPrefix("fe80:"))
        }
        return false
    }

    /// Ends the session on purpose and tells the other Mac.
    public func leave() {
        if let connection, engine?.isReady == true, let data = try? Framing.encode(.bye) {
            self.connection = nil
            connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
        }
        stopNetwork()
        engine = nil
        code = nil
        salt = nil
        offer = nil
        state = .idle
    }

    /// Cuts the connection without a goodbye. Used by tests to stand in for a network failure.
    func simulateDrop() { if let connection { dropped(connection) } }

    /// Disappears without a goodbye and never comes back, like a Mac that lost its power. Used by tests.
    func vanish() {
        stopNetwork()
        engine = nil
        state = .idle
    }

    private func fail(_ message: String) {
        if let fallback = pendingRouteFallback {
            pendingRouteFallback = nil
            var updated = routePlanner
            updated?.recordFailure(message)
            routePlanner = updated
            fallback()
            return
        }
        let lastTransport = transport
        stopNetwork()
        transport = lastTransport
        engine = nil
        code = nil
        salt = nil
        offer = nil
        state = .failed(message)
    }

    private func stopNetwork() {
        generation += 1
        chat = LANChatLog()
        emotes = LANEmoteTracker()
        connectionQuality = nil
        pendingPeerConnection?.cancel()
        pendingPeerConnection = nil
        pendingPeerRequest = nil
        pendingOutboundJoin = nil
        if let addr = activeDirectAddress { approvedPeers.consumeOneTimeApproval(for: addr) }
        activeDirectAddress = nil
        transport = .localBonjour
        activePSKIdentity = "gambora"
        reconnectAttemptCount = 0
        heartbeat?.invalidate()
        heartbeat = nil
        listener?.cancel()
        listener = nil
        let old = connection
        connection = nil
        old?.cancel()
        candidates = []
        resolver.cancel()
        attempting = nil
        joinedEndpoint = nil
        latency = nil
        reconnectDeadline = nil
        refused = []
        isJoinClockRunning = false
        pending.forEach { $0.cancel() }
        pending = []
        lockedUntil = nil
        isAdvertised = false
        port = nil
    }

    private func after(_ seconds: Double, _ body: @escaping @MainActor (LANSession) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated { if let self { body(self) } }
        }
    }
}
