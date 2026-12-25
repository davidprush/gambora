import Network
import XCTest
@testable import GamboraCore
@testable import GamboraNet

final class MatchCodeTests: XCTestCase {
    func testParsing() {
        for text in ["GMB-4829", "gmb-4829", " GMB4829\n", "4829", "gambora://join/GMB-4829", "GAMBORA://join/gmb-4829"] {
            XCTAssertEqual(MatchCode(text)?.description, "GMB-4829", text)
        }
        for text in ["", "GMB-", "GMB-482", "GMB-48291", "GMB-48 9", "KST-4829", "gambora://join", "gambora://open/GMB-4829", "GMB-48é9"] {
            XCTAssertNil(MatchCode(text), text)
        }
    }

    func testDeepLink() {
        let code = MatchCode("GMB-4829")!
        XCTAssertEqual(code.link.absoluteString, "gambora://join/GMB-4829")
        XCTAssertEqual(DeepLink.parse(code.link), code)
        XCTAssertNil(DeepLink.parse(URL(string: "https://join/GMB-4829")!))
        XCTAssertNil(DeepLink.parse(URL(string: "gambora://join/GMB-4829/extra")!))
        XCTAssertTrue(DeepLink.inviteText(code).contains("gambora://join/GMB-4829"))
    }

    func testRandomCodesAreValidAndVaried() {
        let codes = (0..<200).map { _ in MatchCode.random() }
        XCTAssertGreaterThan(Set(codes).count, 190)
        for code in codes { XCTAssertEqual(MatchCode(code.description), code) }
    }

    func testKeyDependsOnCode() {
        XCTAssertEqual(MatchCode("4829")!.preSharedKey().count, 32)
        XCTAssertEqual(MatchCode("4829")!.preSharedKey(), MatchCode("GMB-4829")!.preSharedKey())
        XCTAssertNotEqual(MatchCode("4829")!.preSharedKey(), MatchCode("4828")!.preSharedKey())
    }
}

final class MatchEngineTests: XCTestCase {
    /// Delivers messages both ways until neither side has anything left to say.
    private func pump(_ a: inout MatchEngine, _ b: inout MatchEngine, toB: [LANMessage], toA: [LANMessage] = []) {
        var forB = toB, forA = toA
        var rounds = 0
        while !(forA.isEmpty && forB.isEmpty), rounds < 20 {
            let first = forB, second = forA
            forB = []
            forA = []
            for message in first { forA += b.handle(message).replies }
            for message in second { forB += a.handle(message).replies }
            rounds += 1
        }
        XCTAssertLessThan(rounds, 20, "messages must settle")
    }

    private func pair(side: Side = .white, minutes: Int? = nil) -> (MatchEngine, MatchEngine) {
        var host = MatchEngine(host: "Rowan", side: side, minutes: minutes), guest = MatchEngine(guest: "Mira")
        pump(&host, &guest, toB: [host.greeting()], toA: [guest.greeting()])
        return (host, guest)
    }

    private func play(_ uci: String, _ mover: inout MatchEngine, _ other: inout MatchEngine) {
        let message = mover.playLocal(mover.game.position.move(uci: uci)!)!
        pump(&mover, &other, toB: [message])
    }

    func testOrientationFollowsHostChoice() {
        let (host, guest) = pair(side: .black, minutes: 10)
        XCTAssertEqual(host.localSide, .black)
        XCTAssertEqual(guest.localSide, .white)
        XCTAssertEqual(guest.opponentName, "Rowan")
        XCTAssertEqual(guest.minutes, 10)
        XCTAssertTrue(guest.isLocalTurn)
        XCTAssertFalse(host.isLocalTurn)
    }

    func testMovesStayInSync() {
        var (host, guest) = pair()
        play("e2e4", &host, &guest)
        play("e7e5", &guest, &host)
        XCTAssertEqual(host.game, guest.game)
        XCTAssertNil(guest.playLocal(guest.game.position.legalMoves()[0]), "not the guest's turn")
    }

    func testIllegalOrForgedMoveIsRefused() {
        var (host, guest) = pair()
        let before = guest.game
        XCTAssertFalse(guest.handle(.move(ply: 1, uci: "e2e5", key: "0", revision: 0, clock: nil)).replies.isEmpty)
        XCTAssertFalse(guest.handle(.move(ply: 1, uci: "e2e4", key: "bad", revision: 0, clock: nil)).replies.isEmpty)
        XCTAssertFalse(host.handle(.move(ply: 1, uci: "e2e4", key: "0", revision: 0, clock: nil)).replies.isEmpty, "host's own colour")
        XCTAssertEqual(guest.game, before)
    }

    func testMutualUndo() {
        var (host, guest) = pair()
        play("e2e4", &host, &guest)
        play("e7e5", &guest, &host)
        // The host takes back its move and the reply.
        let request = host.requestUndo()!
        XCTAssertEqual(guest.handle(request).events, [.undoRequested(2)])
        XCTAssertEqual(host.game.moves.count, 2, "nothing changes before the answer")
        pump(&guest, &host, toB: [guest.answerUndo(accept: true)!])
        XCTAssertEqual(host.game.moves.count, 0)
        XCTAssertEqual(host.game, guest.game)
        XCTAssertEqual(host.revision, 1)
        XCTAssertEqual(guest.revision, 1)

        play("d2d4", &host, &guest)
        let second = host.requestUndo()!
        XCTAssertEqual(guest.handle(second).events, [.undoRequested(1)])
        let refusal = guest.answerUndo(accept: false)!
        XCTAssertEqual(host.handle(refusal).events, [.undoDeclined])
        XCTAssertEqual(host.game.moves.count, 1)
    }

    func testReconnectRecoversLostMoveAndLostUndo() {
        var (host, guest) = pair()
        play("e2e4", &host, &guest)
        _ = guest.playLocal(guest.game.position.move(uci: "c7c5")!) // lost on the wire
        XCTAssertEqual(host.game.moves.count, 1)
        pump(&host, &guest, toB: [host.greeting()], toA: [guest.greeting()])
        XCTAssertEqual(host.game.moves.map(\.san), ["e4", "c5"])
        XCTAssertEqual(host.game, guest.game)

        _ = guest.handle(host.requestUndo()!)
        _ = guest.answerUndo(accept: true) // the reply is lost, so only the guest went back
        pump(&host, &guest, toB: [host.greeting()], toA: [guest.greeting()])
        XCTAssertEqual(host.game.moves.count, 0)
        XCTAssertEqual(host.game, guest.game)
    }

    func testResignDrawAndClock() {
        var (host, guest) = pair(minutes: 5)
        host.clocks = (250, 300)
        play("e2e4", &host, &guest)
        XCTAssertEqual(guest.clocks?.white, 250)
        XCTAssertEqual(host.handle(guest.offerDraw()!).events, [.drawOffered])
        XCTAssertEqual(guest.handle(host.answerDraw(accept: false)!).events, [.drawDeclined])
        XCTAssertNil(guest.game.outcome)
        XCTAssertEqual(host.handle(guest.resign()!).events, [.ended])
        XCTAssertEqual(host.game.outcome, GameOutcome(winner: .white, reason: .resignation))
        XCTAssertEqual(guest.game.outcome, host.game.outcome)
    }

    func testVersionMismatchAndFraming() throws {
        var guest = MatchEngine(guest: "Mira")
        XCTAssertEqual(guest.handle(.hello(version: 99, name: "x", snapshot: nil)).events, [.incompatible])
        let frame = try Framing.encode(.undoRequest(ply: 3, count: 2))
        XCTAssertEqual(Framing.length(frame.prefix(4)), frame.count - 4)
        XCTAssertEqual(try JSONDecoder().decode(LANMessage.self, from: frame.dropFirst(4)), .undoRequest(ply: 3, count: 2))
        XCTAssertNil(Framing.length(Data([0xFF, 0xFF, 0xFF, 0xFF])))
        XCTAssertNil(Framing.length(Data([0, 0, 0, 0])))
    }
}

@MainActor
final class LANSessionTests: XCTestCase {
    private func eventually(_ what: String, within seconds: Double = 8, file: StaticString = #filePath, line: UInt = #line, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), what, file: file, line: line)
    }

    private func connect(side: Side = .white) async -> (LANSession, LANSession) {
        let host = LANSession(), guest = LANSession()
        host.host(code: MatchCode("GMB-4829")!, name: "Rowan", side: side, advertise: false)
        await eventually("listener ready") { host.port != nil }
        guest.join(code: MatchCode("GMB-4829")!, name: "Mira",
                   endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: host.port ?? 1)!))
        await eventually("both connected") { host.state == .connected && guest.state == .connected }
        return (host, guest)
    }

    func testLoopbackMatchOverTLS() async {
        let (host, guest) = await connect(side: .black)
        XCTAssertEqual(guest.engine?.localSide, .white)
        XCTAssertTrue(guest.play(guest.engine!.game.position.move(uci: "d2d4")!))
        await eventually("move reaches host") { host.engine?.game.moves.count == 1 }
        XCTAssertTrue(host.play(host.engine!.game.position.move(uci: "g8f6")!))
        await eventually("reply reaches guest") { guest.engine?.game.moves.count == 2 }
        XCTAssertEqual(host.engine?.game, guest.engine?.game)

        XCTAssertTrue(guest.requestUndo())
        await eventually("undo request arrives") { host.engine?.pendingUndo != nil }
        XCTAssertTrue(host.answerUndo(accept: true))
        await eventually("undo applied on both") { guest.engine?.game.moves.isEmpty == true }
        XCTAssertEqual(host.engine?.game, guest.engine?.game)
        await eventually("latency measured") { host.latency != nil && guest.latency != nil }
        host.leave()
        await eventually("guest sees the host leave") { guest.state != .connected }
        guest.leave()
    }

    func testReconnectAfterDrop() async {
        let (host, guest) = await connect()
        XCTAssertTrue(host.play(host.engine!.game.position.move(uci: "e2e4")!))
        await eventually("move arrives") { guest.engine?.game.moves.count == 1 }
        guest.simulateDrop()
        XCTAssertEqual(guest.state, .reconnecting)
        XCTAssertTrue(guest.play(guest.engine!.game.position.move(uci: "e7e5")!), "play continues while offline")
        await eventually("both are back and equal") {
            host.state == .connected && guest.state == .connected && host.engine?.game.moves.count == 2 && host.engine?.game == guest.engine?.game
        }
        host.leave()
        guest.leave()
    }

    func testWrongCodeCannotJoin() async {
        let host = LANSession(), guest = LANSession()
        host.host(code: MatchCode("GMB-4829")!, name: "Rowan", side: .white, advertise: false)
        await eventually("listener ready") { host.port != nil }
        guest.joinTimeout = 2
        guest.join(code: MatchCode("GMB-4828")!, name: "Mira",
                   endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: host.port ?? 1)!))
        await eventually("join fails") { if case .failed = guest.state { return true } else { return false } }
        XCTAssertEqual(host.state, .hosting)
        XCTAssertNil(guest.engine)
        host.leave()
    }

    func testBonjourDiscoveryAndJoinByCode() async throws {
        let name = "Gambora Test \(UInt32.random(in: 1000...9999))"
        let host = LANSession(), guest = LANSession()
        host.host(code: MatchCode("GMB-7K3P")!, name: name, side: .white)
        guest.startBrowsing()
        await eventually("service is discovered", within: 10) { guest.nearby.contains { $0.name == name } }
        XCTAssertEqual(guest.nearby.first { $0.name == name }?.guestSide, .black)
        guest.joinTimeout = 10
        guest.join(code: MatchCode("GMB-7K3P")!, name: "Mira")
        await eventually("joined through Bonjour", within: 12) { host.state == .connected && guest.state == .connected }
        host.leave()
        guest.leave()
        guest.stopBrowsing()
    }
}
