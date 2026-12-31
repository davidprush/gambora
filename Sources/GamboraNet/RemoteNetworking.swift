import Foundation
import GamboraCore
import Network

/// Validation errors for user-entered remote host addresses.
public enum RemoteAddressError: Error, Equatable, Sendable {
    case empty
    case containsWhitespaceOrControl
    case urlNotAllowed
    case pathNotAllowed
    case invalidPort
    case invalidHost

    public var message: String {
        switch self {
        case .empty: return "Enter a Tailscale name or address."
        case .containsWhitespaceOrControl: return "Remove spaces or control characters from the address."
        case .urlNotAllowed: return "Enter a host name or IP address, not a URL."
        case .pathNotAllowed: return "Remove any '/' path from the address."
        case .invalidPort: return "Port must be between 1 and 65535."
        case .invalidHost: return "Enter a valid DNS name (for example peer-mac.tailnet.ts.net) or IP address."
        }
    }
}

/// Validated remote host and optional port. No host names or IPs are hard-coded in Gambora.
public struct RemoteEndpoint: Equatable, Hashable, Sendable {
    public let host: String
    public let port: UInt16?

    public init(host: String, port: UInt16? = nil) {
        self.host = host
        self.port = port
    }

    public static func parse(_ raw: String) -> Result<RemoteEndpoint, RemoteAddressError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        for scalar in trimmed.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control || scalar.properties.isBidiControl {
                return .failure(.containsWhitespaceOrControl)
            }
        }
        if trimmed.contains("://") || trimmed.lowercased().hasPrefix("gambora:") {
            return .failure(.urlNotAllowed)
        }
        if trimmed.contains("/") || trimmed.contains("?") || trimmed.contains("#") || trimmed.contains("@") {
            return .failure(.pathNotAllowed)
        }

        let hostPart: String
        var portPart: UInt16?

        if trimmed.hasPrefix("[") {
            guard let close = trimmed.firstIndex(of: "]") else { return .failure(.invalidHost) }
            hostPart = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close])
            let rest = trimmed[trimmed.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":") else { return .failure(.invalidPort) }
                let pStr = String(rest.dropFirst())
                guard !pStr.isEmpty, let p = UInt16(pStr), p >= 1 else { return .failure(.invalidPort) }
                portPart = p
            }
            guard isValidIPv6(hostPart) else { return .failure(.invalidHost) }
            return .success(RemoteEndpoint(host: hostPart.lowercased(), port: portPart))
        }

        let colonCount = trimmed.filter { $0 == ":" }.count
        if colonCount == 1 {
            let parts = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            hostPart = String(parts[0])
            let pStr = String(parts[1])
            guard !pStr.isEmpty, let p = UInt16(pStr), p >= 1 else { return .failure(.invalidPort) }
            portPart = p
        } else if colonCount > 1 {
            // Bare IPv6 literal without port
            guard isValidIPv6(trimmed) else { return .failure(.invalidHost) }
            return .success(RemoteEndpoint(host: trimmed.lowercased(), port: nil))
        } else {
            hostPart = trimmed
        }

        guard !hostPart.isEmpty else { return .failure(.invalidHost) }
        if isValidIPv4(hostPart) || isValidHostname(hostPart) {
            return .success(RemoteEndpoint(host: hostPart.lowercased(), port: portPart))
        }
        return .failure(.invalidHost)
    }

    public var isTailscaleName: Bool {
        host.hasSuffix(".ts.net")
    }

    public var isTailscaleIP: Bool {
        guard let octets = Self.ipv4Octets(host) else { return false }
        // Tailscale CGNAT range: 100.64.0.0/10 (100.64.x.x - 100.127.x.x)
        return octets[0] == 100 && (64...127).contains(octets[1])
    }

    public var isLoopback: Bool {
        host == "127.0.0.1" || host == "::1" || host == "localhost"
    }

    public var formatted: String {
        if let port {
            return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        }
        return host
    }

    private static func ipv4Octets(_ s: String) -> [Int]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var out: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.allSatisfy(\.isASCII), p.allSatisfy(\.isNumber) else { return nil }
            if p.count > 1 && p.first == "0" { return nil }
            guard let v = Int(p), (0...255).contains(v) else { return nil }
            out.append(v)
        }
        return out
    }

    private static func isValidIPv4(_ s: String) -> Bool { ipv4Octets(s) != nil }

    private static func isValidIPv6(_ s: String) -> Bool {
        var addr = in6_addr()
        return s.withCString { inet_pton(AF_INET6, $0, &addr) == 1 }
    }

    private static func isValidHostname(_ s: String) -> Bool {
        guard s.count <= 253 else { return false }
        let clean = s.hasSuffix(".") ? String(s.dropLast()) : s
        guard !clean.isEmpty else { return false }
        let labels = clean.split(separator: ".", omittingEmptySubsequences: false)
        // Reject all-numeric hostnames that failed IPv4
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return false }
        for label in labels {
            guard (1...63).contains(label.count) else { return false }
            guard label.first != "-", label.last != "-" else { return false }
            for ch in label {
                guard ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-") else { return false }
            }
        }
        return true
    }
}

/// Plain-text remote invite (never placed into gambora:// links per D5).
public struct RemoteInvite: Equatable, Sendable {
    public let endpoint: RemoteEndpoint
    public let code: MatchCode
    public let salt: MatchSalt?

    public init(endpoint: RemoteEndpoint, code: MatchCode, salt: MatchSalt? = nil) {
        self.endpoint = endpoint
        self.code = code
        self.salt = salt
    }

    public var text: String {
        var lines = [endpoint.formatted, "Code \(code)"]
        if let salt { lines.append("Salt \(salt.hex)") }
        return lines.joined(separator: "\n")
    }

    public static func parse(_ text: String) -> RemoteInvite? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var endpoint: RemoteEndpoint?
        var code: MatchCode?
        var salt: MatchSalt?
        for line in lines {
            if line.lowercased().hasPrefix("code ") {
                let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                code = MatchCode(String(raw))
            } else if line.lowercased().hasPrefix("salt ") {
                let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                salt = MatchSalt(String(raw))
            } else if endpoint == nil {
                if case .success(let ep) = RemoteEndpoint.parse(line) {
                    endpoint = ep
                }
            }
        }
        guard let endpoint, let code else { return nil }
        return RemoteInvite(endpoint: endpoint, code: code, salt: salt)
    }
}

/// Display-only connection quality label derived from ping/pong round-trip time.
public enum ConnectionQuality: String, Equatable, Sendable {
    case good = "Good"
    case slow = "Slow"
    case relay = "Relay"

    public static func classify(latencyMs: Double) -> ConnectionQuality {
        if latencyMs < 80 { return .good }
        if latencyMs < 180 { return .slow }
        return .relay
    }
}

/// Whether a match is running over local Bonjour or a direct remote (Tailscale) address.
public enum ConnectionTransport: String, Equatable, Sendable {
    case localBonjour = "LAN"
    case tailscaleDirect = "Tailscale"
}

/// Ordered routes tried when joining a match.
public enum ConnectionRoute: Equatable, Hashable, Sendable {
    case bonjour(name: String)
    case tailscaleName(host: String, port: UInt16)
    case tailscaleIP(address: String, port: UInt16)

    public var label: String {
        switch self {
        case .bonjour: return "Local network (Bonjour)"
        case .tailscaleName: return "Tailscale name"
        case .tailscaleIP: return "Tailscale address"
        }
    }

    public var detail: String {
        switch self {
        case .bonjour(let name): return name
        case .tailscaleName(let host, let port): return "\(host):\(port)"
        case .tailscaleIP(let address, let port): return "\(address):\(port)"
        }
    }

    public var defaultTimeout: TimeInterval {
        switch self {
        case .bonjour: return 4.0
        case .tailscaleName, .tailscaleIP: return 8.0
        }
    }
}

public enum RouteAttemptStatus: Equatable, Sendable {
    case notTried
    case trying
    case connected(latencyMs: Double?)
    case failed(String)
}

public struct RoutePlanEntry: Identifiable, Equatable, Sendable {
    public let id: Int
    public let route: ConnectionRoute
    public let timeout: TimeInterval
    public var status: RouteAttemptStatus
    public var startedAt: Date?

    public init(id: Int, route: ConnectionRoute, timeout: TimeInterval? = nil, status: RouteAttemptStatus = .notTried, startedAt: Date? = nil) {
        self.id = id
        self.route = route
        self.timeout = timeout ?? route.defaultTimeout
        self.status = status
        self.startedAt = startedAt
    }
}

/// Deterministic ordered fallback planner: Bonjour first, then Tailscale MagicDNS name, then Tailscale 100.x IP.
public struct RemoteRoutePlanner: Equatable, Sendable {
    public private(set) var entries: [RoutePlanEntry]
    public private(set) var activeIndex: Int?

    public init(bonjourMatchName: String?, remoteName: RemoteEndpoint?, fallbackIP: RemoteEndpoint?, defaultPort: UInt16 = 0) {
        var list: [RoutePlanEntry] = []
        if let bonjourMatchName {
            list.append(RoutePlanEntry(id: list.count, route: .bonjour(name: bonjourMatchName)))
        }
        if let remoteName {
            let p = remoteName.port ?? defaultPort
            if remoteName.isTailscaleIP {
                list.append(RoutePlanEntry(id: list.count, route: .tailscaleIP(address: remoteName.host, port: p)))
            } else {
                list.append(RoutePlanEntry(id: list.count, route: .tailscaleName(host: remoteName.host, port: p)))
            }
        }
        if let fallbackIP {
            let p = fallbackIP.port ?? defaultPort
            let route = ConnectionRoute.tailscaleIP(address: fallbackIP.host, port: p)
            if !list.contains(where: { $0.route == route }) {
                list.append(RoutePlanEntry(id: list.count, route: route))
            }
        }
        self.entries = list
        self.activeIndex = nil
    }

    public var current: RoutePlanEntry? {
        guard let activeIndex, entries.indices.contains(activeIndex) else { return nil }
        return entries[activeIndex]
    }

    public var isExhausted: Bool {
        !entries.isEmpty && entries.allSatisfy {
            if case .failed = $0.status { return true }
            return false
        }
    }

    @discardableResult
    public mutating func begin(at now: Date = Date()) -> RoutePlanEntry? {
        guard !entries.isEmpty else { return nil }
        activeIndex = 0
        entries[0].status = .trying
        entries[0].startedAt = now
        return entries[0]
    }

    /// Marks the active route failed and advances to the next route in order.
    @discardableResult
    public mutating func recordFailure(_ reason: String, at now: Date = Date()) -> RoutePlanEntry? {
        guard let idx = activeIndex, entries.indices.contains(idx) else { return nil }
        entries[idx].status = .failed(reason)
        let next = idx + 1
        if entries.indices.contains(next) {
            activeIndex = next
            entries[next].status = .trying
            entries[next].startedAt = now
            return entries[next]
        }
        activeIndex = nil
        return nil
    }

    public mutating func recordSuccess(latencyMs: Double? = nil) {
        guard let idx = activeIndex, entries.indices.contains(idx) else { return }
        entries[idx].status = .connected(latencyMs: latencyMs)
    }

    /// Checks whether the current route has timed out using an injected clock.
    @discardableResult
    public mutating func checkTimeout(now: Date) -> RoutePlanEntry? {
        guard let idx = activeIndex, entries.indices.contains(idx),
              case .trying = entries[idx].status,
              let started = entries[idx].startedAt else { return nil }
        if now.timeIntervalSince(started) >= entries[idx].timeout {
            return recordFailure("Timed out after \(Int(entries[idx].timeout)) s", at: now)
        }
        return entries[idx]
    }
}

/// Passive Tailscale availability status. Gambora never installs, starts or configures Tailscale.
public enum TailscaleAvailability: Equatable, Sendable {
    case available
    case unavailable(String)

    public static let unavailableMessage = "Tailscale is not available on this Mac. Local play is unchanged; remote play needs Tailscale on both Macs."

    /// Passive check without running external commands or showing dialogs: inspects active utun / 100.64.0.0/10 interfaces.
    public static func detectPassively() -> TailscaleAvailability {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return .unavailable(unavailableMessage)
        }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    if case .success(let ep) = RemoteEndpoint.parse(ip), ep.isTailscaleIP {
                        return .available
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return .unavailable(unavailableMessage)
    }
}

/// Approval policy for a remote peer.
public enum PeerApprovalKind: String, Codable, Equatable, Sendable {
    case always
    case once
}

/// A remote peer approved by the user. Stored locally only; never transmitted in chat or saved games.
public struct ApprovedPeer: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var address: String
    public var fallbackIP: String?
    public var approval: PeerApprovalKind
    public var lastConnectedAt: Date?

    public init(id: UUID = UUID(), label: String, address: String, fallbackIP: String? = nil, approval: PeerApprovalKind = .always, lastConnectedAt: Date? = nil) {
        self.id = id
        self.label = label
        self.address = address.lowercased()
        self.fallbackIP = fallbackIP?.lowercased()
        self.approval = approval
        self.lastConnectedAt = lastConnectedAt
    }

    public func matches(address candidate: String) -> Bool {
        let norm = candidate.lowercased()
        if address == norm { return true }
        if let fallbackIP, fallbackIP == norm { return true }
        return false
    }
}

/// Incoming remote connection waiting for explicit user approval.
public struct PendingPeerRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let label: String
    public let address: String
    public let requestedAt: Date

    public init(id: UUID = UUID(), label: String, address: String, requestedAt: Date = Date()) {
        self.id = id
        self.label = label
        self.address = address.lowercased()
        self.requestedAt = requestedAt
    }
}

/// Local atomically-written approved-peer store (separate from games and settings).
@MainActor
public final class ApprovedPeerStore: ObservableObject {
    @Published public private(set) var peers: [ApprovedPeer] = []
    private let fileURL: URL?

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ApprovedPeer].self, from: data) {
            self.peers = decoded
        }
    }

    public static func inMemory(initial: [ApprovedPeer] = []) -> ApprovedPeerStore {
        let store = ApprovedPeerStore(fileURL: nil)
        store.peers = initial
        return store
    }

    public func isApproved(address: String) -> Bool {
        peers.contains { $0.matches(address: address) }
    }

    public func peer(for address: String) -> ApprovedPeer? {
        peers.first { $0.matches(address: address) }
    }

    @discardableResult
    public func approve(label: String, address: String, fallbackIP: String? = nil, kind: PeerApprovalKind = .always) -> ApprovedPeer {
        let norm = address.lowercased()
        if let idx = peers.firstIndex(where: { $0.matches(address: norm) }) {
            peers[idx].label = label
            peers[idx].address = norm
            if let fallbackIP { peers[idx].fallbackIP = fallbackIP.lowercased() }
            peers[idx].approval = kind
            peers[idx].lastConnectedAt = Date()
            save()
            return peers[idx]
        }
        let peer = ApprovedPeer(label: label, address: norm, fallbackIP: fallbackIP, approval: kind, lastConnectedAt: Date())
        peers.append(peer)
        save()
        return peer
    }

    /// Consumes a one-time approval after the match ends so the next connection asks again.
    public func consumeOneTimeApproval(for address: String) {
        let before = peers.count
        peers.removeAll { $0.matches(address: address) && $0.approval == .once }
        if peers.count != before { save() }
    }

    public func rename(id: UUID, label: String) {
        guard let idx = peers.firstIndex(where: { $0.id == id }) else { return }
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        peers[idx].label = clean
        save()
    }

    public func remove(id: UUID) {
        peers.removeAll { $0.id == id }
        save()
    }

    public func reset() {
        peers = []
        save()
    }

    private func save() {
        guard let fileURL else { return }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(peers) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Friendly voice-free emotes negotiated as an optional protocol feature ("emotes").
public enum LANEmote: String, CaseIterable, Codable, Identifiable, Sendable {
    case wave
    case smile
    case clap
    case goodGame
    case star
    case cheer

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .wave: return "Wave"
        case .smile: return "Smile"
        case .clap: return "Clap"
        case .goodGame: return "Good game"
        case .star: return "Star"
        case .cheer: return "Cheer"
        }
    }

    public var symbol: String {
        switch self {
        case .wave: return "hand.wave.fill"
        case .smile: return "face.smiling.fill"
        case .clap: return "hands.clap.fill"
        case .goodGame: return "handshake.fill"
        case .star: return "star.fill"
        case .cheer: return "party.popper.fill"
        }
    }
}

public struct LANEmoteEvent: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let emote: LANEmote
    public let fromOpponent: Bool
    public let sentAt: Date

    public init(id: UUID = UUID(), emote: LANEmote, fromOpponent: Bool, sentAt: Date = Date()) {
        self.id = id
        self.emote = emote
        self.fromOpponent = fromOpponent
        self.sentAt = sentAt
    }
}

/// Rate-limited emote state for one match. Negotiated via hello.features ("emotes").
public struct LANEmoteTracker: Equatable, Sendable {
    public static let feature = "emotes"
    public static let burst = 5
    public static let window = 10.0

    public private(set) var peerSupportsEmotes = false
    public private(set) var recent: [LANEmoteEvent] = []
    private var sentTimes: [Date] = []
    private var heardTimes: [Date] = []
    private var seen: Set<UUID> = []

    public init() {}

    public mutating func noteHello(features: [String]?) {
        peerSupportsEmotes = features?.contains(Self.feature) == true
    }

    public mutating func canSend(at now: Date = Date()) -> Bool {
        guard peerSupportsEmotes else { return false }
        sentTimes.removeAll { now.timeIntervalSince($0) > Self.window }
        return sentTimes.count < Self.burst
    }

    public mutating func recordOutgoing(_ emote: LANEmote, id: UUID = UUID(), at now: Date = Date()) -> LANEmoteEvent? {
        guard canSend(at: now) else { return nil }
        sentTimes.append(now)
        seen.insert(id)
        let ev = LANEmoteEvent(id: id, emote: emote, fromOpponent: false, sentAt: now)
        recent.append(ev)
        if recent.count > 20 { recent.removeFirst(recent.count - 20) }
        return ev
    }

    public mutating func recordIncoming(_ emote: LANEmote, id: UUID, at now: Date = Date()) -> LANEmoteEvent? {
        guard peerSupportsEmotes, !seen.contains(id) else { return nil }
        heardTimes.removeAll { now.timeIntervalSince($0) > Self.window }
        guard heardTimes.count < Self.burst * 2 else { return nil }
        heardTimes.append(now)
        seen.insert(id)
        let ev = LANEmoteEvent(id: id, emote: emote, fromOpponent: true, sentAt: now)
        recent.append(ev)
        if recent.count > 20 { recent.removeFirst(recent.count - 20) }
        return ev
    }
}
