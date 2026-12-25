import Foundation
import GamboraCore
import Network

public struct NearbyMatch: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Colour the guest will play, when the host announced it.
    public let guestSide: Side?
    public let endpoint: NWEndpoint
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
    /// Round trip time in milliseconds.
    public private(set) var latency: Double?
    /// Port of the running listener, once it is ready.
    public private(set) var port: UInt16?

    public var onChange: (() -> Void)?
    public var onEvent: ((MatchEngine.Event) -> Void)?

    /// Seconds a join attempt may take, and how long a guest keeps trying to come back.
    public var joinTimeout = 6.0
    public var reconnectWindow = 90.0

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var candidates: [NWEndpoint] = []
    private var joinedEndpoint: NWEndpoint?
    private var attempting: NWEndpoint?
    private let resolver = ServiceResolver()
    private var key = Data()
    private var generation = 0
    private var lostAt: Date?
    private var heartbeat: Timer?
    private var lastHeard = Date()

    public init() {}

    // MARK: Parameters

    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("gambora".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = true
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    // MARK: Host

    /// Starts listening. The name is shown to nearby players, so it should not be a computer name. The code itself is never broadcast.
    public func host(code: MatchCode = .random(), name: String, side: Side, minutes: Int? = nil, start: Position = .start, advertise: Bool = true) {
        leave()
        self.code = code
        key = code.preSharedKey()
        engine = MatchEngine(host: name, side: side, minutes: minutes, start: start)
        do {
            let listener = try NWListener(using: LANSession.parameters(key: key))
            if advertise {
                let record = NWTXTRecord(["v": "1", "guest": side.other.name.lowercased()])
                listener.service = NWListener.Service(name: String(name.prefix(40)), type: LANSession.serviceType, txtRecord: record)
            }
            listener.stateUpdateHandler = { [weak self, weak listener] newState in
                MainActor.assumeIsolated {
                    guard let self, let listener, self.listener === listener else { return }
                    switch newState {
                    case .ready:
                        self.port = listener.port?.rawValue
                        self.onChange?()
                    case .failed(let error):
                        self.stopNetwork()
                        self.state = .failed("The match could not be opened on this network. \(error.localizedDescription)")
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] incoming in
                MainActor.assumeIsolated { self?.accept(incoming) }
            }
            self.listener = listener
            state = .hosting
            listener.start(queue: .main)
        } catch {
            state = .failed("The match could not be opened. \(error.localizedDescription)")
        }
    }

    /// A new connection counts only after its TLS handshake, which proves the caller knows the code.
    private func accept(_ incoming: NWConnection) {
        incoming.stateUpdateHandler = { [weak self, weak incoming] newState in
            MainActor.assumeIsolated {
                guard let self, let incoming else { return }
                switch newState {
                case .ready:
                    if self.connection != nil, self.state == .connected, Date().timeIntervalSince(self.lastHeard) < 5 {
                        incoming.cancel()
                        return
                    }
                    self.attach(incoming)
                case .failed, .cancelled: self.dropped(incoming)
                default: break
                }
            }
        }
        incoming.start(queue: .main)
    }

    // MARK: Guest

    public func startBrowsing() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: LANSession.serviceType, domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.updateNearby(results) }
        }
        self.browser = browser
        isBrowsing = true
        browser.start(queue: .main)
        onChange?()
    }

    public func stopBrowsing() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
        nearby = []
    }

    private func updateNearby(_ results: Set<NWBrowser.Result>) {
        nearby = results.compactMap { result in
            guard case .service(let name, _, let domain, _) = result.endpoint else { return nil }
            var side: Side?
            if case .bonjour(let record) = result.metadata { side = record["guest"] == "white" ? .white : record["guest"] == "black" ? .black : nil }
            return NearbyMatch(id: name + "." + domain, name: name, guestSide: side, endpoint: result.endpoint)
        }.sorted { $0.name < $1.name }
        if state == .joining, connection == nil, joinedEndpoint == nil {
            candidates = nearby.map(\.endpoint)
            tryNext()
        }
    }

    /// Joins with a code. Without an endpoint, every match found on the network is tried until one accepts the code.
    public func join(code: MatchCode, name: String, endpoint: NWEndpoint? = nil) {
        let found = nearby
        leave()
        self.code = code
        key = code.preSharedKey()
        engine = MatchEngine(guest: name)
        candidates = endpoint.map { [$0] } ?? found.map(\.endpoint)
        state = .joining
        if endpoint == nil { startBrowsing() }
        let attempt = generation
        after(joinTimeout) { session in
            guard session.generation == attempt, session.state == .joining else { return }
            session.fail("No match with code \(code) answered. Check the code and that both Macs are on the same network.")
        }
        tryNext()
    }

    private func tryNext() {
        guard state == .joining, connection == nil, !candidates.isEmpty else { return }
        let next = candidates.removeFirst()
        // One silent host must not use up the whole join time.
        let attempt = generation, share = candidates.isEmpty ? joinTimeout : 2.5
        after(share) { session in
            guard session.generation == attempt, session.state == .joining, session.attempting == next else { return }
            session.connection?.cancel()
            session.connection = nil
            session.tryNext()
        }
        open(next)
    }

    /// Resolves the service again on every attempt, so a host that came back on another port is still found.
    private func open(_ endpoint: NWEndpoint) {
        attempting = endpoint
        let attempt = generation
        resolver.resolve(endpoint) { [weak self] target in
            guard let self, self.generation == attempt, self.connection == nil, self.attempting == endpoint else { return }
            self.connect(to: target, service: endpoint)
        }
        if state == .reconnecting {
            after(4) { session in
                if session.generation == attempt, session.state == .reconnecting, session.connection == nil { session.scheduleReconnect() }
            }
        }
    }

    private func connect(to target: NWEndpoint, service endpoint: NWEndpoint) {
        let attempt = NWConnection(to: target, using: LANSession.parameters(key: key))
        connection = attempt
        attempt.stateUpdateHandler = { [weak self, weak attempt] newState in
            MainActor.assumeIsolated {
                guard let self, let attempt else { return }
                switch newState {
                case .ready:
                    self.joinedEndpoint = endpoint
                    self.attach(attempt)
                case .waiting, .failed, .cancelled: self.dropped(attempt)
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
        lostAt = nil
        lastHeard = Date()
        receive(connection)
        if let greeting = engine?.greeting() { send(greeting) }
        startHeartbeat()
    }

    private func dropped(_ connection: NWConnection) {
        guard self.connection === connection else { return }
        self.connection = nil
        connection.cancel()
        latency = nil
        guard let engine else { return }
        if engine.isReady, !engine.game.isOver {
            lostAt = lostAt ?? Date()
            state = .reconnecting
            if engine.role == .guest { scheduleReconnect() }
        } else if engine.isReady {
            state = .idle
        } else if state == .joining {
            tryNext()
        }
    }

    private func scheduleReconnect() {
        let attempt = generation
        after(1) { session in
            guard session.generation == attempt, session.state == .reconnecting, session.connection == nil, let endpoint = session.joinedEndpoint else { return }
            if let lost = session.lostAt, Date().timeIntervalSince(lost) > session.reconnectWindow {
                session.fail("The connection was lost and the other Mac did not come back.")
                return
            }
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
        guard var current = engine else { return }
        let result = current.handle(message)
        engine = current
        result.replies.forEach(send)
        for event in result.events {
            switch event {
            case .started, .synced: state = .connected
            case .latency(let value): latency = value
            case .opponentLeft:
                onEvent?(event)
                stopNetwork()
                state = .failed("The other player left the match.")
                return
            case .incompatible:
                onEvent?(event)
                fail("The other Mac runs a different Gambora version.")
                return
            default: break
            }
            onEvent?(event)
        }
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
                if Date().timeIntervalSince(self.lastHeard) > 8 { self.dropped(connection) } else { self.send(.ping(Date().timeIntervalSince1970)) }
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

    /// Ends the session on purpose and tells the other Mac.
    public func leave() {
        if let connection, engine?.isReady == true, let data = try? Framing.encode(.bye) {
            self.connection = nil
            connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
        }
        stopNetwork()
        engine = nil
        code = nil
        state = .idle
    }

    /// Cuts the connection without a goodbye. Used by tests to stand in for a network failure.
    func simulateDrop() { if let connection { dropped(connection) } }

    private func fail(_ message: String) {
        stopNetwork()
        engine = nil
        state = .failed(message)
    }

    private func stopNetwork() {
        generation += 1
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
        lostAt = nil
        port = nil
    }

    private func after(_ seconds: Double, _ body: @escaping @MainActor (LANSession) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated { if let self { body(self) } }
        }
    }
}
