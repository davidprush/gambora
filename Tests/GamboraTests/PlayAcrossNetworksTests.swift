import Foundation
import GamboraAI
import GamboraCore
@testable import GamboraNet
import GamboraReplay
@testable import GamboraUI
import XCTest

final class PlayAcrossNetworksTests: XCTestCase {
    // MARK: - Address validation & remote invite

    func testRemoteEndpointValidationAcceptsValidHostsAndRejectsInvalidInput() {
        switch RemoteEndpoint.parse("peer-mac.tailnet.ts.net") {
        case .success(let ep):
            XCTAssertEqual(ep.host, "peer-mac.tailnet.ts.net")
            XCTAssertNil(ep.port)
            XCTAssertTrue(ep.isTailscaleName)
            XCTAssertFalse(ep.isTailscaleIP)
        case .failure(let err):
            XCTFail("Unexpected failure: \(err)")
        }

        switch RemoteEndpoint.parse("host-two.tailnet.ts.net:54321") {
        case .success(let ep):
            XCTAssertEqual(ep.host, "host-two.tailnet.ts.net")
            XCTAssertEqual(ep.port, 54321)
        case .failure(let err):
            XCTFail("Unexpected failure: \(err)")
        }

        switch RemoteEndpoint.parse("100.64.12.34:51000") {
        case .success(let ep):
            XCTAssertEqual(ep.host, "100.64.12.34")
            XCTAssertEqual(ep.port, 51000)
            XCTAssertTrue(ep.isTailscaleIP)
        case .failure(let err):
            XCTFail("Unexpected failure: \(err)")
        }

        XCTAssertEqual(RemoteEndpoint.parse(""), .failure(.empty))
        XCTAssertEqual(RemoteEndpoint.parse("   "), .failure(.empty))
        XCTAssertEqual(RemoteEndpoint.parse("http://peer-mac.tailnet.ts.net"), .failure(.urlNotAllowed))
        XCTAssertEqual(RemoteEndpoint.parse("gambora://join/GMB-123456"), .failure(.urlNotAllowed))
        XCTAssertEqual(RemoteEndpoint.parse("peer-mac.tailnet.ts.net/match"), .failure(.pathNotAllowed))
        XCTAssertEqual(RemoteEndpoint.parse("peer mac.tailnet.ts.net"), .failure(.containsWhitespaceOrControl))
        XCTAssertEqual(RemoteEndpoint.parse("peer-mac.tailnet.ts.net:0"), .failure(.invalidPort))
        XCTAssertEqual(RemoteEndpoint.parse("peer-mac.tailnet.ts.net:70000"), .failure(.invalidPort))
        XCTAssertEqual(RemoteEndpoint.parse("-bad-host-"), .failure(.invalidHost))
    }

    func testRemoteInvitePlainTextAndNeverInDeepLink() {
        let ep = RemoteEndpoint(host: "peer-mac.tailnet.ts.net", port: 54321)
        let code = MatchCode("GMB-K7M4Q2")!
        let salt = MatchSalt.random()
        let invite = RemoteInvite(endpoint: ep, code: code, salt: salt)
        XCTAssertFalse(invite.text.contains("gambora://"))
        let parsed = RemoteInvite.parse(invite.text)
        XCTAssertEqual(parsed, invite)
        // Deep links carry only the code, never an address.
        XCTAssertNil(DeepLink.parse(URL(string: "gambora://join/GMB-K7M4Q2/peer-mac.tailnet.ts.net")!))
    }

    // MARK: - Ordered route fallback

    func testOrderedRouteFallbackBonjourThenTailscaleNameThenIP() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var planner = RemoteRoutePlanner(
            bonjourMatchName: "Dad's Mac",
            remoteName: RemoteEndpoint(host: "peer-mac.tailnet.ts.net", port: 54321),
            fallbackIP: RemoteEndpoint(host: "100.64.0.2", port: 54321)
        )
        XCTAssertEqual(planner.entries.count, 3)
        XCTAssertEqual(planner.entries[0].route, .bonjour(name: "Dad's Mac"))
        XCTAssertEqual(planner.entries[1].route, .tailscaleName(host: "peer-mac.tailnet.ts.net", port: 54321))
        XCTAssertEqual(planner.entries[2].route, .tailscaleIP(address: "100.64.0.2", port: 54321))

        let first = planner.begin(at: t0)
        XCTAssertEqual(first?.id, 0)
        XCTAssertEqual(planner.entries[0].status, .trying)

        // Not timed out at +3 s
        _ = planner.checkTimeout(now: t0.addingTimeInterval(3))
        XCTAssertEqual(planner.activeIndex, 0)

        // Timed out at +4 s -> advances to Tailscale MagicDNS name
        let second = planner.checkTimeout(now: t0.addingTimeInterval(4))
        XCTAssertEqual(second?.id, 1)
        if case .failed = planner.entries[0].status {} else { XCTFail("Expected Bonjour route to fail") }
        XCTAssertEqual(planner.entries[1].status, .trying)

        // Fail MagicDNS -> advances to 100.x IP
        let third = planner.recordFailure("Unreachable", at: t0.addingTimeInterval(12))
        XCTAssertEqual(third?.id, 2)
        XCTAssertEqual(planner.entries[2].status, .trying)

        planner.recordSuccess(latencyMs: 62)
        XCTAssertEqual(planner.entries[2].status, .connected(latencyMs: 62))
        XCTAssertFalse(planner.isExhausted)
    }

    func testConnectionQualityClassification() {
        XCTAssertEqual(ConnectionQuality.classify(latencyMs: 25), .good)
        XCTAssertEqual(ConnectionQuality.classify(latencyMs: 120), .slow)
        XCTAssertEqual(ConnectionQuality.classify(latencyMs: 240), .relay)
    }

    // MARK: - Approved peer store

    @MainActor
    func testApprovedPeerStoreApproveOnceRenameRemoveAndPersistence() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-peers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "approved-peers.json")

        let store = ApprovedPeerStore(fileURL: file)
        XCTAssertFalse(store.isApproved(address: "peer-mac.tailnet.ts.net"))

        let alwaysPeer = store.approve(label: "Kid's Mac", address: "peer-mac.tailnet.ts.net", kind: .always)
        XCTAssertTrue(store.isApproved(address: "PEER-MAC.TAILNET.TS.NET"))
        store.rename(id: alwaysPeer.id, label: "Kid's Air")
        XCTAssertEqual(store.peer(for: "peer-mac.tailnet.ts.net")?.label, "Kid's Air")

        _ = store.approve(label: "Guest Mac", address: "100.64.5.6", kind: .once)
        XCTAssertTrue(store.isApproved(address: "100.64.5.6"))
        store.consumeOneTimeApproval(for: "100.64.5.6")
        XCTAssertFalse(store.isApproved(address: "100.64.5.6"))
        XCTAssertTrue(store.isApproved(address: "peer-mac.tailnet.ts.net"))

        // Reload from disk verifies atomic persistence
        let reloaded = ApprovedPeerStore(fileURL: file)
        XCTAssertTrue(reloaded.isApproved(address: "peer-mac.tailnet.ts.net"))
        reloaded.remove(id: alwaysPeer.id)
        XCTAssertFalse(reloaded.isApproved(address: "peer-mac.tailnet.ts.net"))
    }

    // MARK: - Loopback direct join, peer approval, emotes, reconnect & fair play

    @MainActor
    func testLoopbackDirectJoinPeerApprovalEmotesChatAndReconnect() async throws {
        let host = LANSession()
        host.bindLoopbackOnly = true
        host.requireRemoteApproval = true
        host.requireApprovalForLoopback = true
        host.approvedPeers = .inMemory()

        let guest = LANSession()
        guest.requireRemoteApproval = true
        guest.requireApprovalForLoopback = true
        guest.approvedPeers = .inMemory()

        let code = MatchCode.random()
        let lockedRules = MatchRules(minutes: 10, incrementSeconds: 0, hints: false, liveEval: false, allowTakebacks: false)
        host.host(code: code, name: "Dad's Mac", side: .white, rules: lockedRules, advertise: false)

        try await waitUntil(timeout: 5) { host.port != nil }
        let port = try XCTUnwrap(host.port)
        let ep = RemoteEndpoint(host: "127.0.0.1", port: port)

        // Guest joins -> held for outbound approval because peer is not approved yet
        guest.joinDirect(endpoint: ep, code: code, salt: nil, name: "Kid's Mac", peerLabel: "Dad's Mac")
        XCTAssertNotNil(guest.pendingPeerRequest)
        XCTAssertEqual(guest.state, .idle)

        // Approve outbound on guest -> connects to host -> held on host until host approves!
        guest.approvePendingPeer(kind: .always)
        try await waitUntil(timeout: 5) { host.pendingPeerRequest != nil }
        XCTAssertEqual(host.state, .hosting) // Match has NOT started before host approval!

        // Host approves -> encrypted TLS-PSK match starts with locked rules!
        host.approvePendingPeer(kind: .once)
        try await waitUntil(timeout: 5) { host.state == .connected && guest.state == .connected }

        XCTAssertEqual(host.transport, .tailscaleDirect)
        XCTAssertEqual(guest.transport, .tailscaleDirect)
        XCTAssertEqual(guest.engine?.rules, lockedRules)
        XCTAssertTrue(host.emotes.peerSupportsEmotes)
        XCTAssertTrue(guest.emotes.peerSupportsEmotes)

        // Play a move, send chat, and send a voice-free emote over the encrypted remote connection
        var receivedEmote: LANEmoteEvent?
        guest.onEmote = { receivedEmote = $0 }
        let e2e4 = try XCTUnwrap(host.engine?.game.position.move(san: "e4"))
        XCTAssertTrue(host.play(e2e4))
        XCTAssertNil(host.sendChat("Good luck!"))
        XCTAssertTrue(host.sendEmote(.clap))

        try await waitUntil(timeout: 5) {
            guest.engine?.game.moves.count == 1 && guest.chat.entries.count == 1 && receivedEmote?.emote == .clap
        }

        // Simulate drop -> both enter reconnecting, then reconnect and restore moves & clocks
        guest.simulateDrop()
        try await waitUntil(timeout: 5) { guest.state == .reconnecting }
        try await waitUntil(timeout: 8) { host.state == .connected && guest.state == .connected }
        XCTAssertEqual(guest.engine?.game.moves.count, 1)

        host.leave()
        guest.leave()
        // One-time approval on host is consumed after leave
        XCTAssertFalse(host.approvedPeers.isApproved(address: "127.0.0.1"))
    }

    func testEmoteRateLimitAndOlderPeerNegotiation() {
        var tracker = LANEmoteTracker()
        // Older 1.4.0 peer does not advertise "emotes"
        tracker.noteHello(features: [LANFeature.chat, LANFeature.rules])
        XCTAssertFalse(tracker.peerSupportsEmotes)
        XCTAssertNil(tracker.recordOutgoing(.wave))

        // 1.5.0 peer advertises "emotes"
        tracker.noteHello(features: [LANFeature.chat, LANFeature.rules, LANFeature.emotes])
        XCTAssertTrue(tracker.peerSupportsEmotes)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for _ in 0..<LANEmoteTracker.burst {
            XCTAssertNotNil(tracker.recordOutgoing(.smile, at: now))
        }
        // 6th emote in 10 s window is rate-limited
        XCTAssertNil(tracker.recordOutgoing(.smile, at: now))
        // After window passes, allowed again
        XCTAssertNotNil(tracker.recordOutgoing(.smile, at: now.addingTimeInterval(LANEmoteTracker.window + 1)))
    }

    // MARK: - Direct Tailscale join matching, fallback & failure states

    @MainActor
    func testDirectJoinIgnoresNonMatchingBonjourPeer() {
        let session = LANSession()
        session.approvedPeers = .inMemory()
        session.requireRemoteApproval = false
        session.stage(nearby: [("Other Mac", Side.white, MatchRules.standard)])
        defer { session.leave() }

        let target = RemoteEndpoint(host: "peer-mac.tailnet.ts.net", port: 54321)
        XCTAssertNil(session.matchingNearbyPeer(for: target, peerLabel: "Kid's Mac"))

        session.joinDirect(endpoint: target, code: MatchCode.random(), salt: nil, name: "Dad", peerLabel: "Kid's Mac")
        XCTAssertEqual(session.transport, .tailscaleDirect)
        if case .tailscaleName = session.routePlanner?.entries.first?.route {} else {
            XCTFail("Expected .tailscaleName first route, got \(String(describing: session.routePlanner?.entries.first?.route))")
        }
        let hasBonjour = session.routePlanner?.entries.contains(where: {
            if case .bonjour = $0.route { return true }
            return false
        }) ?? false
        XCTAssertFalse(hasBonjour)
    }

    @MainActor
    func testDirectJoinMissingPortEntersFailedState() {
        let session = LANSession()
        session.approvedPeers = .inMemory()
        session.requireRemoteApproval = false
        defer { session.leave() }

        let missingPort = RemoteEndpoint(host: "peer-mac.tailnet.ts.net", port: nil)
        session.joinDirect(endpoint: missingPort, code: MatchCode.random(), salt: nil, name: "Dad")
        if case .failed(let msg) = session.state {
            XCTAssertTrue(msg.lowercased().contains("port"))
        } else {
            XCTFail("Expected .failed state for missing port, got \(session.state)")
        }
    }

    @MainActor
    func testDirectJoinFallsBackFromMatchingBonjourToDirectAndFallbackIPThenFails() async throws {
        let session = LANSession()
        session.approvedPeers = .inMemory()
        session.requireRemoteApproval = false
        session.remoteJoinTimeoutOverride = 0.25
        // Stage a matching Bonjour peer whose endpoint is unreachable so Bonjour times out and falls back
        session.stage(nearby: [("peer-mac", Side.white, MatchRules.standard)])
        defer { session.leave() }

        let primary = RemoteEndpoint(host: "192.0.2.1", port: 54321)
        let fallback = RemoteEndpoint(host: "192.0.2.2", port: 54321)
        XCTAssertNotNil(session.matchingNearbyPeer(for: primary, peerLabel: "peer-mac"))

        session.joinDirect(endpoint: primary, code: MatchCode.random(), salt: nil, name: "Dad", fallbackIP: fallback, peerLabel: "peer-mac")

        try await waitUntil(timeout: 4.0) {
            if case .failed = session.state { return true }
            return false
        }

        if case .failed(let msg) = session.state {
            XCTAssertTrue(msg.contains("192.0.2.1") || msg.lowercased().contains("could not reach"))
        } else {
            XCTFail("Expected .failed state after fallback exhaustion, got \(session.state)")
        }
        XCTAssertEqual(session.transport, .tailscaleDirect)
        let failedCount = session.routePlanner?.entries.filter {
            if case .failed = $0.status { return true }
            return false
        }.count ?? 0
        XCTAssertGreaterThanOrEqual(failedCount, 2)
    }

    // MARK: - Family album, legacy profile migration & Handicap advisor

    @MainActor
    func testFamilyAlbumNotesFavouritesAndBackwardCompatDecode() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-album-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try ArchiveStore(folder: dir)
        let whiteID = UUID(), blackID = UUID()
        var g = Game()
        _ = g.play(g.position.move(san: "e4")!)
        _ = g.play(g.position.move(san: "e5")!)
        let entry = ArchivedGame(title: "Dad vs Kid", game: g, white: "Dad", black: "Kid",
                                 whiteProfileID: whiteID, blackProfileID: blackID, isRemoteMatch: true)
        try store.save(entry)
        try store.setFamilyNote("Great knight fork!", for: entry.id)
        try store.toggleFavourite(for: entry.id)

        let reloaded = try ArchiveStore(folder: dir)
        let fetched = try XCTUnwrap(reloaded.games.first(where: { $0.id == entry.id }))
        XCTAssertTrue(fetched.isFamilyGame)
        XCTAssertEqual(fetched.familyNote, "Great knight fork!")
        XCTAssertEqual(fetched.isFavourite, true)
        XCTAssertEqual(fetched.isRemoteMatch, true)

        // Verify 1.4.0 JSON without 1.5.0 fields decodes cleanly
        let legacyData = try JSONEncoder().encode(ArchivedGame(title: "Legacy", game: g, white: "White", black: "Black"))
        let decoded = try JSONDecoder().decode(ArchivedGame.self, from: legacyData)
        XCTAssertNil(decoded.familyNote)
        XCTAssertNil(decoded.isFavourite)
        XCTAssertNil(decoded.isRemoteMatch)
    }

    func testLegacyKidFriendlyJSONMigratesAndDropsFieldOnSave() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-profile-mig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "profiles.json")

        // Create a baseline file, inject legacy kidFriendly / isKidFriendly keys, reload, and re-save.
        let initial = ProfileStore(fileURL: url)
        try initial.selectActive(initial.db.profiles[0].id)
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var arr = try XCTUnwrap(obj["profiles"] as? [[String: Any]])
        arr[0]["kidFriendly"] = true
        arr[0]["isKidFriendly"] = true
        obj["profiles"] = arr
        try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]).write(to: url)

        let migrated = ProfileStore(fileURL: url)
        XCTAssertEqual(migrated.db.profiles.count, initial.db.profiles.count)
        try migrated.selectActive(migrated.db.profiles[0].id)
        let savedText = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(savedText.contains("kidFriendly"))
        XCTAssertFalse(savedText.contains("isKidFriendly"))
    }

    func testHandicapAdvisorSuggestions() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-profiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let profiles = ProfileStore(fileURL: dir.appending(path: "profiles.json"))
        let p0 = profiles.db.profiles[0]

        // HandicapAdvisor: <3 games -> nil
        let p1 = profiles.db.profiles[1]
        var g = Game()
        _ = g.play(g.position.move(san: "f3")!)
        _ = g.play(g.position.move(san: "e5")!)
        _ = g.play(g.position.move(san: "g4")!)
        _ = g.play(g.position.move(san: "Qh4#")!)
        let twoGames = (0..<2).map { i in
            ArchivedGame(date: Date().addingTimeInterval(Double(-i * 60)), title: "Family", game: g, white: "Kid", black: "Dad",
                         whiteProfileID: p0.id, blackProfileID: p1.id)
        }
        XCTAssertNil(HandicapAdvisor.suggest(recentGames: twoGames, whiteProfileID: p0.id, blackProfileID: p1.id))

        // Black wins 4 of 4 -> suggests Black gives Pawn odds
        let fourGames = (0..<4).map { i in
            ArchivedGame(date: Date().addingTimeInterval(Double(-i * 60)), title: "Family", game: g, white: "Kid", black: "Dad",
                         whiteProfileID: p0.id, blackProfileID: p1.id)
        }
        let suggestion = try XCTUnwrap(HandicapAdvisor.suggest(recentGames: fourGames, whiteProfileID: p0.id, blackProfileID: p1.id))
        XCTAssertEqual(suggestion.recommendedOdds.kind, .pawnF)
        XCTAssertEqual(suggestion.recommendedOdds.giver, .black)
    }

    // MARK: - Feature gates: Sparring hidden & Grok off

    func testSparringHiddenAndGrokDisabledByDefault() {
        XCTAssertFalse(SparringFeature.isAvailable)
        XCTAssertFalse(SparringFeature.isEnabled(SparringConfig(isEnabled: true)))
        XCTAssertFalse(GrokCoachFeature.isAvailable)
        XCTAssertFalse(GrokCoachFeature.isEnabled(userOptIn: true))
    }

    // MARK: - Helper

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { XCTFail("Timed out waiting for condition"); return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
