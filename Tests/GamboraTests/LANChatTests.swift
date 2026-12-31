import GamboraCore
import GamboraReplay
import Network
import XCTest
@testable import GamboraNet
@testable import GamboraUI

/// The messages exactly as 1.0 and 1.1 declare them.
private enum OldMessage: Codable, Equatable {
    case hello(version: Int, name: String, snapshot: MatchSnapshot?)
    case sync(MatchSnapshot)
    case move(ply: Int, uci: String, key: String, revision: Int, clock: Double?)
    case ping(Double)
    case bye
}

final class LANChatProtocolTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func linked() -> LANChatLog {
        var log = LANChatLog()
        XCTAssertTrue(log.greeted([LANFeature.chat]).isEmpty)
        return log
    }

    private func text(_ message: LANMessage) -> String? { if case .chat(_, let text, _) = message { return text } else { return nil } }

    func testTheVersionStaysAndTheHelloListsChat() {
        XCTAssertEqual(MatchEngine.version, 2)
        guard case .hello(let version, _, _, let features) = MatchEngine(guest: "Mira").greeting() else { return XCTFail("no hello") }
        XCTAssertEqual(version, 2)
        XCTAssertEqual(features, ["chat", "rules", "emotes"])
    }

    func testOlderVersionsReadTheNewHello() throws {
        for engine in [MatchEngine(host: "Rowan", side: .white, rules: .open(minutes: 10)), MatchEngine(guest: "Mira")] {
            guard case .hello(let version, let name, let snapshot, _) = engine.greeting() else { return XCTFail("no hello") }
            let read = try JSONDecoder().decode(OldMessage.self, from: JSONEncoder().encode(engine.greeting()))
            XCTAssertEqual(read, .hello(version: version, name: name, snapshot: snapshot))
        }
    }

    func testTheHelloOfOlderVersionsIsRead() throws {
        let engine = MatchEngine(host: "Rowan", side: .white, rules: .open(minutes: 10))
        guard case .hello(_, _, let snapshot, _) = engine.greeting() else { return XCTFail("no hello") }
        let old = try JSONEncoder().encode(OldMessage.hello(version: 2, name: "Rowan", snapshot: snapshot))
        let read = try JSONDecoder().decode(LANMessage.self, from: old)
        XCTAssertEqual(read, .hello(version: 2, name: "Rowan", snapshot: snapshot, features: nil))
        var guest = MatchEngine(guest: "Mira"), log = LANChatLog()
        XCTAssertEqual(guest.handle(read).events, [.started])
        XCTAssertTrue(log.greeted(nil).isEmpty)
        XCTAssertFalse(log.peerSupportsChat)
        XCTAssertEqual(log.write("Hello"), .failure(.unsupported), "Nothing an older version cannot read is ever sent")
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testUnknownFeaturesAreIgnored() {
        var log = LANChatLog()
        _ = log.greeted(["emoji", "chat", "later"])
        XCTAssertTrue(log.isLinked)
        _ = log.greeted(["later"])
        XCTAssertFalse(log.isLinked)
    }

    func testFraming() throws {
        for message in [LANMessage.chat(id: UUID(), text: "Zug um Zug \u{265E} \"quoted\" 你好", sentAt: 12.5), .chatAck(id: UUID())] {
            let frame = try Framing.encode(message)
            XCTAssertEqual(Framing.length(frame.prefix(4)), frame.count - 4)
            XCTAssertEqual(try JSONDecoder().decode(LANMessage.self, from: frame.dropFirst(4)), message)
        }
        let longest = String(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", count: 200)
        XCTAssertLessThan(try Framing.encode(.chat(id: UUID(), text: longest, sentAt: 0)).count, Framing.limit)
    }

    func testChatNeverTouchesTheGame() {
        var engine = MatchEngine(host: "Rowan", side: .white, rules: .open(minutes: 10))
        let before = engine.greeting()
        let result = engine.handle(.chat(id: UUID(), text: "e2e4", sentAt: 0))
        XCTAssertTrue(result.replies.isEmpty && result.events.isEmpty)
        XCTAssertEqual(engine.greeting(), before)
    }

    func testFiveHundredCharacters() {
        XCTAssertEqual(LANChatRules.clean(String(repeating: "a", count: 500)), .success(String(repeating: "a", count: 500)))
        XCTAssertEqual(LANChatRules.clean(String(repeating: "a", count: 501)), .failure(.tooLong))
        XCTAssertEqual(LANChatRules.clean(String(repeating: "\u{1F600}", count: 500)), .success(String(repeating: "\u{1F600}", count: 500)), "An emoji is one character")
        XCTAssertEqual(LANChatRules.clean("a" + String(repeating: "\u{0301}", count: 9_000)), .failure(.tooLong), "One character of endless accents is no way around")
        // The receiving side holds the same limit.
        var log = linked()
        let result = log.handle(.chat(id: UUID(), text: String(repeating: "a", count: 501), sentAt: 0), now: now)
        XCTAssertNil(result.added)
        XCTAssertTrue(result.replies.isEmpty && log.entries.isEmpty)
    }

    func testCleaning() {
        XCTAssertEqual(LANChatRules.clean("  Good\nluck\t! \u{0007}\u{001B}[31m"), .success("Good luck ! [31m"))
        XCTAssertEqual(LANChatRules.clean("safe\u{202E}txt.exe"), .success("safetxt.exe"))
        XCTAssertEqual(LANChatRules.clean(" \n\t "), .failure(.empty))
    }

    func testRateLimit() {
        var log = linked()
        for i in 0..<5 { if case .failure = log.write("\(i)", now: now.addingTimeInterval(Double(i))) { XCTFail("message \(i)") } }
        XCTAssertEqual(log.write("six", now: now.addingTimeInterval(5)), .failure(.tooFast))
        XCTAssertEqual(log.write("six", now: now.addingTimeInterval(9.9)), .failure(.tooFast))
        XCTAssertEqual(log.entries.count, 5)
        if case .failure = log.write("six", now: now.addingTimeInterval(10)) { XCTFail("The first message is ten seconds old") }
        XCTAssertEqual(log.write("seven", now: now.addingTimeInterval(10.5)), .failure(.tooFast))
    }

    func testAFloodFromThePeerIsDropped() {
        var log = linked()
        for i in 0..<200 { _ = log.handle(.chat(id: UUID(), text: "\(i)", sentAt: 0), now: now) }
        XCTAssertEqual(log.entries.count, LANChatRules.flood)
        XCTAssertNotNil(log.handle(.chat(id: UUID(), text: "later", sentAt: 0), now: now.addingTimeInterval(11)).added)
        XCTAssertEqual(log.entries.last?.time, now.addingTimeInterval(11), "The time is that of this Mac")
    }

    func testQueueWaitsForTheConnection() throws {
        var log = linked()
        XCTAssertEqual(try log.write("one", now: now).get().compactMap(text), ["one"])
        log.unlinked()
        XCTAssertEqual(log.entries.map(\.delivery), [.queued], "Not confirmed yet, so it waits")
        for i in 0..<19 { XCTAssertEqual(try log.write("w\(i)", now: now.addingTimeInterval(Double(i + 1) * 3)).get(), []) }
        XCTAssertEqual(log.queued.count, 20)
        XCTAssertEqual(log.write("too many", now: now.addingTimeInterval(100)), .failure(.queueFull))
        let sent = log.greeted(["chat"])
        XCTAssertEqual(sent.compactMap(text), ["one"] + (0..<19).map { "w\($0)" }, "In the order they were written")
        XCTAssertTrue(log.queued.isEmpty)
        for case .chat(let id, _, _) in sent { _ = log.handle(.chatAck(id: id)) }
        log.unlinked()
        XCTAssertTrue(log.greeted(["chat"]).isEmpty, "Nothing is sent twice after it was confirmed")
    }

    func testARepeatIsConfirmedButShownOnce() {
        var log = linked()
        let id = UUID(), message = LANMessage.chat(id: id, text: "hi", sentAt: 0)
        XCTAssertNotNil(log.handle(message, now: now).added)
        let again = log.handle(message, now: now)
        XCTAssertNil(again.added)
        XCTAssertEqual(again.replies, [.chatAck(id: id)])
        XCTAssertEqual(log.entries.count, 1)
    }

    func testOnlyTheOwnMessagesAreConfirmed() {
        var log = linked()
        let id = UUID()
        _ = log.handle(.chat(id: id, text: "hi", sentAt: 0), now: now)
        _ = log.write("yo", now: now)
        _ = log.handle(.chatAck(id: UUID()))
        XCTAssertEqual(log.entries.map(\.delivery), [.delivered, .sent])
        _ = log.handle(.chatAck(id: log.entries[1].id))
        XCTAssertEqual(log.entries.map(\.delivery), [.delivered, .delivered])
    }

    func testBeforeTheHelloNothingIsTaken() {
        var log = LANChatLog()
        let result = log.handle(.chat(id: UUID(), text: "hi", sentAt: 0))
        XCTAssertTrue(result.replies.isEmpty && result.added == nil && log.entries.isEmpty)
    }

    func testHistoryIsBounded() {
        var log = linked()
        for i in 0..<700 { _ = log.handle(.chat(id: UUID(), text: "\(i)", sentAt: 0), now: now.addingTimeInterval(Double(i))) }
        XCTAssertEqual(log.entries.count, LANChatRules.history)
        XCTAssertEqual(log.entries.last?.text, "699")
    }

    func testClear() {
        var log = linked()
        _ = log.write("sent", now: now)
        log.unlinked()
        _ = log.greeted(["chat"])
        log.clear()
        XCTAssertTrue(log.entries.isEmpty)
        log.unlinked()
        _ = log.write("waiting", now: now)
        log.clear()
        XCTAssertEqual(log.entries.map(\.text), ["waiting"], "What still has to go out stays")
    }
}

/// Two whole apps on one Mac, over the real encrypted connection.
@MainActor
final class LANChatSessionTests: XCTestCase {
    private let code = MatchCode("GMB-4829KX")!

    private func eventually(_ what: String, within seconds: Double = 8, file: StaticString = #filePath, line: UInt = #line, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), what, file: file, line: line)
    }

    private func app() throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return AppModel(settings: AppSettings(defaults: nil), archive: try ArchiveStore(folder: folder, seedSamples: false), quiet: true)
    }

    private func connect(_ host: AppModel, _ guest: AppModel) async {
        host.lan.host(code: code, name: "Rowan", side: .white, advertise: false)
        await eventually("listener ready") { host.lan.port != nil }
        guest.lan.join(code: code, name: "Mira", endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: host.lan.port ?? 1)!), salt: host.lan.salt!)
        await eventually("both connected") { host.lan.state == .connected && guest.lan.state == .connected && host.opponent == .lan && guest.opponent == .lan }
    }

    private func write(_ text: String, _ app: AppModel) {
        app.chat.draft = text
        app.chat.send()
    }

    func testMessagesArriveBothWaysAndAreCounted() async throws {
        let host = try app(), guest = try app()
        guest.hud.setOn(true)
        await connect(host, guest)
        for app in [host, guest] {
            XCTAssertTrue(app.chat.peerSupportsChat)
            XCTAssertEqual(app.hud.mode(.chat), .minimized, "A quiet pill at the start of a match")
            XCTAssertTrue(app.hud.minimized.contains(.chat))
        }
        write("Good luck!", host)
        XCTAssertEqual(host.chat.draft, "")
        await eventually("it arrives") { guest.chat.entries.map(\.text) == ["Good luck!"] }
        await eventually("it is confirmed") { host.chat.entries.first?.delivery == .delivered }
        XCTAssertEqual(guest.chat.unread, 1)
        XCTAssertEqual(host.chat.unread, 0, "Own messages are never unread")

        guest.hud.restore(.chat)
        await eventually("opening reads it") { guest.chat.unread == 0 }
        write("You too", guest)
        await eventually("the answer") { host.chat.entries.count == 2 }
        XCTAssertEqual(host.chat.entries.map(\.isMine), [true, false])
        write("two", host)
        await eventually("seen at once") { guest.chat.entries.count == 3 }
        XCTAssertEqual(guest.chat.unread, 0)

        // Shaded, minimized and hidden all count.
        for (index, step) in [HUDPanelManager.toggleShade, HUDPanelManager.minimize, HUDPanelManager.hide].enumerated() {
            step(guest.hud)(.chat)
            write("n\(index)", host)
            await eventually("message \(index)") { guest.chat.entries.count == 4 + index }
            XCTAssertEqual(guest.chat.unread, index + 1)
        }
        guest.hud.restore(.chat)
        guest.hud.toggleShade(.chat)
        guest.tab = .replay
        XCTAssertFalse(guest.chat.isOnScreen(), "Another page hides the chat too")
        guest.tab = .play
        await eventually("reading clears the count") { guest.chat.unread == 0 }
        XCTAssertEqual(host.game, guest.game, "Chat leaves the game alone")
        host.leaveMatch()
        await eventually("the guest sees it") { guest.lan.state != .connected }
        guest.leaveMatch()
    }

    func testLimitsAreToldToThePlayer() async throws {
        let host = try app(), guest = try app()
        await connect(host, guest)
        write(String(repeating: "x", count: 501), host)
        XCTAssertEqual(host.chat.refusal, .tooLong)
        XCTAssertEqual(host.chat.draft.count, 501, "The text is not lost")
        for i in 0..<5 { write("\(i)", host) }
        write("six", host)
        XCTAssertEqual(host.chat.refusal, .tooFast)
        XCTAssertEqual(host.chat.draft, "six")
        host.chat.draft = "six!"
        XCTAssertNil(host.chat.refusal)
        await eventually("five arrive") { guest.chat.entries.count == 5 }
        XCTAssertEqual(guest.lan.state, .connected)
        host.leaveMatch()
        guest.leaveMatch()
    }

    func testMessagesWaitWhileReconnecting() async throws {
        let host = try app(), guest = try app()
        await connect(host, guest)
        write("before", guest)
        await eventually("arrives") { host.chat.entries.count == 1 }
        guest.lan.simulateDrop()
        XCTAssertEqual(guest.lan.state, .reconnecting)
        write("while away", guest)
        write("and another", guest)
        XCTAssertNil(guest.chat.refusal)
        XCTAssertEqual(guest.chat.entries.suffix(2).map(\.delivery), [.queued, .queued])
        await eventually("all arrive in order") { host.chat.entries.map(\.text) == ["before", "while away", "and another"] }
        await eventually("confirmed") { guest.chat.entries.allSatisfy { $0.delivery == .delivered } }
        XCTAssertEqual(guest.lan.state, .connected)
        host.leaveMatch()
        guest.leaveMatch()
    }

    func testChatEndsWithTheMatch() async throws {
        let host = try app(), guest = try app()
        await connect(host, guest)
        write("secret plan", host)
        await eventually("arrives") { guest.chat.entries.count == 1 }
        guest.chat.draft = "half written"
        host.leaveMatch()
        XCTAssertTrue(host.chat.entries.isEmpty && host.lan.chat.entries.isEmpty)
        XCTAssertEqual(host.lan.sendChat("late"), .offline)
        await eventually("the guest side is closed") { guest.lan.state != .connected }
        guest.leaveMatch()
        XCTAssertTrue(guest.chat.entries.isEmpty)
        await connect(guest, host)
        for app in [host, guest] {
            XCTAssertTrue(app.chat.entries.isEmpty, "A new match starts empty")
            XCTAssertEqual(app.chat.unread, 0)
            XCTAssertEqual(app.chat.draft, "")
        }
        host.leaveMatch()
        guest.leaveMatch()
    }

    /// One side greets like 1.0 and 1.1. The match runs as always, with no chat and no disconnect.
    func testAnOlderVersionPlaysOnWithoutChat() async throws {
        for hostIsOld in [true, false] {
            let host = try app(), guest = try app(), new = hostIsOld ? guest : host
            (hostIsOld ? host : guest).lan.greetsLikeOlderVersions = true
            await connect(host, guest)
            XCTAssertFalse(new.chat.peerSupportsChat)
            XCTAssertEqual(new.hud.mode(.chat), .hidden)
            write("Hello?", new)
            XCTAssertEqual(new.chat.refusal, .unsupported)
            XCTAssertTrue(new.lan.chat.entries.isEmpty)
            XCTAssertTrue(host.lan.play(host.lan.engine!.game.position.move(uci: "e2e4")!))
            await eventually("move arrives") { guest.lan.engine?.game.moves.count == 1 }
            guest.lan.simulateDrop()
            await eventually("back again") { host.lan.state == .connected && guest.lan.state == .connected }
            XCTAssertEqual(new.lan.sendChat("Hello?"), .unsupported)
            XCTAssertTrue(guest.lan.play(guest.lan.engine!.game.position.move(uci: "e7e5")!))
            await eventually("reply arrives") { host.lan.engine?.game.moves.count == 2 }
            try await Task.sleep(nanoseconds: 300_000_000)
            XCTAssertEqual(host.lan.state, .connected)
            XCTAssertEqual(guest.lan.state, .connected)
            host.leaveMatch()
            guest.leaveMatch()
        }
    }

    func testMuteSilencesButStillCounts() async throws {
        let host = try app(), guest = try app()
        await connect(host, guest)
        var sounds = 0
        guest.chat.onArrival = { sounds += 1 }
        write("one", host)
        await eventually("one") { guest.chat.entries.count == 1 }
        guest.chat.isMuted = true
        write("two", host)
        await eventually("two") { guest.chat.entries.count == 2 }
        XCTAssertEqual(sounds, 1)
        XCTAssertEqual(guest.chat.unread, 2)
        host.leaveMatch()
        guest.leaveMatch()
    }
}
