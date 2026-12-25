import AppKit
import GamboraAI
import GamboraCore
import GamboraReplay
import Network
import SwiftUI
import XCTest
@testable import GamboraNet
@testable import GamboraUI

/// The snapshot exactly as 1.0, 1.1 and 1.2 declare it.
private struct OldSnapshot: Codable, Equatable {
    var matchID: UUID
    var hostSide: Side
    var minutes: Int?
    var startFEN: String
    var moves: [String]
    var revision: Int
    var outcome: GameOutcome?
    var whiteClock: Double?
    var blackClock: Double?
}

private enum OldMessage: Codable {
    case hello(version: Int, name: String, snapshot: OldSnapshot?, features: [String]? = nil)
    case sync(OldSnapshot)
}

private let strict = MatchRules(minutes: 10, incrementSeconds: 5)

/// Every way to change one rule.
private let changes: [(String, (inout MatchRules) -> Void)] = [
    ("minutes", { $0.minutes = 30 }), ("no clock", { $0.minutes = nil }), ("increment", { $0.incrementSeconds = 10 }), ("hints", { $0.hints.toggle() }),
    ("evaluation", { $0.liveEval.toggle() }), ("takebacks", { $0.allowTakebacks.toggle() })
]

/// Sends a message through JSON and reads it as another version would.
private func wire<Out: Encodable, In: Decodable>(_ value: Out, as type: In.Type) throws -> In { try JSONDecoder().decode(type, from: JSONEncoder().encode(value)) }

final class MatchRulesTests: XCTestCase {
    func testNetworkDefaultsAreStrict() {
        let rules = MatchRules.standard
        XCTAssertFalse(rules.hints || rules.liveEval || rules.allowTakebacks)
        XCTAssertEqual(rules.timeControl, TimeControl(minutes: 10))
        XCTAssertEqual(strict.summary, "10+5 · Hints Off · Eval Off · Undo Off")
        XCTAssertEqual(MatchRules.open(minutes: nil).summary, "No clock · Hints On · Eval On · Undo On")
        XCTAssertEqual(TimeControl.presets.map(\.title), ["No clock", "3+2", "5+0", "10+0", "10+5", "15+10", "30+0"])
        XCTAssertEqual(MatchRules(minutes: nil, incrementSeconds: 5).incrementSeconds, 0, "Without a clock there is nothing to add to")
    }

    func testRulesSurviveJSONAndTheBonjourRecord() throws {
        for control in TimeControl.presets {
            for bits in 0..<8 {
                let rules = MatchRules(minutes: control.minutes, incrementSeconds: control.increment, hints: bits & 1 > 0, liveEval: bits & 2 > 0, allowTakebacks: bits & 4 > 0)
                XCTAssertEqual(try wire(rules, as: MatchRules.self), rules)
                XCTAssertEqual(MatchRules(record: rules.record), rules)
                let snapshot = MatchEngine(host: "Rowan", side: .white, rules: rules).snapshot
                XCTAssertEqual(try wire(snapshot, as: MatchSnapshot.self), snapshot)
                XCTAssertEqual(snapshot.rules, rules)
            }
        }
        XCTAssertEqual(strict.record, "10+5 h0 e0 t0")
        for text in ["", "10", "10+5", "10+5 h0 e0", "10+5 h2 e0 t0", "10+5 e0 h0 t0", "-1+0 h0 e0 t0", "0+5 h0 e0 t0", "9999+0 h0 e0 t0", "10+5 h0 e0 t0 x", "+10+5 h0 e0 t0"] {
            XCTAssertNil(MatchRules(record: text), text)
        }
    }

    func testSnapshotsOfOlderVersionsAllowEverything() throws {
        let id = UUID()
        for minutes in [nil, 10] as [Int?] {
            let old = OldSnapshot(matchID: id, hostSide: .black, minutes: minutes, startFEN: Position.start.fen, moves: ["e2e4"], revision: 3, whiteClock: 500, blackClock: 600)
            let read = try wire(old, as: MatchSnapshot.self)
            XCTAssertNil(read.statedRules)
            XCTAssertEqual(read.rules, MatchRules(minutes: minutes, incrementSeconds: 0, hints: true, liveEval: true, allowTakebacks: true))
            XCTAssertEqual(try wire(read, as: OldSnapshot.self), old)
        }
        // The other way round, an older version reads a snapshot with rules.
        let new = MatchEngine(host: "Rowan", side: .white, rules: strict).snapshot
        let read = try wire(new, as: OldSnapshot.self)
        XCTAssertEqual(read.minutes, 10)
        XCTAssertEqual(read.matchID, new.matchID)
    }
}

final class FairPlayEngineTests: XCTestCase {
    private func pump(_ a: inout MatchEngine, _ b: inout MatchEngine, toB: [LANMessage], toA: [LANMessage] = []) {
        var forB = toB, forA = toA, rounds = 0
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

    private func pair(_ rules: MatchRules, side: Side = .white) -> (host: MatchEngine, guest: MatchEngine) {
        var host = MatchEngine(host: "Rowan", side: side, rules: rules), guest = MatchEngine(guest: "Mira")
        pump(&host, &guest, toB: [host.greeting()], toA: [guest.greeting()])
        return (host, guest)
    }

    private func play(_ uci: String, _ mover: inout MatchEngine, _ other: inout MatchEngine) {
        let message = mover.playLocal(mover.game.position.move(uci: uci)!)!
        XCTAssertEqual(other.handle(message).replies, [])
    }

    private func hello(_ snapshot: MatchSnapshot?, features: [String]? = LANFeature.all) -> LANMessage {
        .hello(version: 2, name: "Other", snapshot: snapshot, features: features)
    }

    func testTheGuestTakesTheRulesOfTheHost() {
        for rules in [strict, .standard, .open(minutes: 3), MatchRules(minutes: nil, hints: true)] {
            let (host, guest) = pair(rules, side: .black)
            XCTAssertEqual(host.rules, rules)
            XCTAssertEqual(guest.rules, rules)
            XCTAssertEqual(guest.snapshot.rules, rules)
            XCTAssertTrue(host.peerKeepsRules && guest.peerKeepsRules)
        }
    }

    func testAChangedRuleIsRefusedInSyncAndHello() {
        for (name, change) in changes {
            for toGuest in [true, false] {
                for asHello in [true, false] {
                    var (host, guest) = pair(strict)
                    play("e2e4", &host, &guest)
                    var target = toGuest ? guest : host
                    let before = target.snapshot
                    // The forged copy is newer, so without the check it would be taken.
                    var forged = before, rules = strict
                    change(&rules)
                    forged.statedRules = rules
                    forged.minutes = rules.minutes
                    forged.moves += ["e7e5"]
                    let result = target.handle(asHello ? hello(forged) : .sync(forged))
                    XCTAssertTrue(result.events.contains(.tamperingRefused), name)
                    XCTAssertEqual(target.snapshot, before, "\(name): nothing of the forged copy is used")
                    XCTAssertEqual(target.rules, strict, name)
                    if asHello { XCTAssertEqual(result.replies, [.sync(before)], "The true state is sent back") }
                }
            }
        }
    }

    func testRulesCannotBeLeftOutSplitOrReplaced() {
        var (host, guest) = pair(strict)
        play("e2e4", &host, &guest)
        let before = guest.snapshot
        // Left out by a Mac that knows them.
        var forged = before
        forged.statedRules = nil
        forged.moves += ["e7e5"]
        XCTAssertEqual(guest.handle(.sync(forged)).events, [.tamperingRefused])
        // The minutes for older versions do not match the rules.
        forged.statedRules = strict
        forged.minutes = 60
        XCTAssertEqual(guest.handle(.sync(forged)).events, [.tamperingRefused])
        // A whole new match in the middle of this one.
        let other = MatchEngine(host: "Rowan", side: .white, rules: .open(minutes: nil)).snapshot
        XCTAssertEqual(guest.handle(hello(other)).events, [.synced, .tamperingRefused])
        XCTAssertEqual(guest.handle(.sync(other)).events, [], "Another match is none of our business")
        // A later hello without the feature does not switch the rules off.
        _ = host.handle(hello(nil, features: nil))
        XCTAssertTrue(host.peerKeepsRules)
        XCTAssertEqual(host.increment, 5)
        XCTAssertEqual(guest.snapshot, before)
    }

    func testImpossibleRulesAreNotAdopted() {
        for (minutes, increment) in [(0, 0), (-5, 0), (Int.max, 0), (10, -1), (10, 100_000)] {
            var bad = MatchEngine(host: "Rowan", side: .white, rules: strict).snapshot
            bad.statedRules?.minutes = minutes
            bad.statedRules?.incrementSeconds = increment
            bad.minutes = minutes
            var guest = MatchEngine(guest: "Mira")
            let result = guest.handle(hello(bad))
            XCTAssertEqual(result.events, [.incompatible], "\(minutes)+\(increment)")
            XCTAssertEqual(result.replies, [.bye])
            XCTAssertFalse(guest.isReady)
        }
    }

    func testTakebacksAreRefusedByTheProtocol() {
        var (host, guest) = pair(strict)
        play("e2e4", &host, &guest)
        play("e7e5", &guest, &host)
        XCTAssertNil(host.requestUndo())
        XCTAssertNil(guest.requestUndo())
        XCTAssertNil(host.sentUndo)
        let before = host.snapshot
        // A changed app asks anyway.
        let result = host.handle(.undoRequest(ply: 2, count: 1))
        XCTAssertEqual(result.replies, [.undoReply(accepted: false, ply: 2, count: 1)])
        XCTAssertEqual(result.events, [])
        XCTAssertNil(host.pendingUndo)
        XCTAssertNil(host.answerUndo(accept: true))
        XCTAssertTrue(host.handle(.undoReply(accepted: true, ply: 2, count: 1)).events.isEmpty)
        // Or claims that a takeback has already happened.
        var forged = before
        forged.moves = ["e2e4"]
        forged.revision = 1
        XCTAssertEqual(host.handle(.sync(forged)).events, [.tamperingRefused])
        XCTAssertEqual(host.handle(hello(forged)).events, [.synced, .tamperingRefused])
        XCTAssertEqual(host.snapshot, before)
    }

    func testTakebacksWorkWhenAllowed() {
        var rules = strict
        rules.allowTakebacks = true
        var (host, guest) = pair(rules)
        play("e2e4", &host, &guest)
        play("e7e5", &guest, &host)
        XCTAssertEqual(guest.handle(host.requestUndo()!).events, [.undoRequested(2)])
        XCTAssertEqual(host.handle(guest.answerUndo(accept: true)!).events, [.undone(2)])
        XCTAssertTrue(host.game.moves.isEmpty)
        XCTAssertEqual(host.game, guest.game)
        XCTAssertEqual(host.rules, rules)
    }

    func testIncrementIsAddedAfterEveryMoveOnBothMacs() {
        for (minutes, increment) in [(3, 2), (10, 5), (15, 10), (5, 0), (30, 0)] {
            var (host, guest) = pair(MatchRules(minutes: minutes, incrementSeconds: increment))
            let full = Double(minutes * 60)
            var white = full, black = full
            for (index, uci) in ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "e1g1", "g8f6"].enumerated() {
                // The clock of the side to move runs on both Macs.
                let spent = Double(index) + 1.5
                if index % 2 == 0 { white -= spent } else { black -= spent }
                host.clocks = (white, black)
                guest.clocks = (white, black)
                if index % 2 == 0 { play(uci, &host, &guest) } else { play(uci, &guest, &host) }
                if index % 2 == 0 { white += Double(increment) } else { black += Double(increment) }
                for engine in [host, guest] {
                    XCTAssertEqual(engine.clocks!.white, white, accuracy: 1e-9, "\(minutes)+\(increment) after \(uci)")
                    XCTAssertEqual(engine.clocks!.black, black, accuracy: 1e-9, "\(minutes)+\(increment) after \(uci)")
                }
            }
        }
    }

    func testNoClockHasNoIncrementAndARefusedMoveGetsNone() {
        var (host, guest) = pair(MatchRules(minutes: nil, incrementSeconds: 5))
        play("e2e4", &host, &guest)
        XCTAssertNil(host.clocks)
        XCTAssertNil(guest.clocks)

        (host, guest) = pair(strict)
        XCTAssertNil(guest.playLocal(guest.game.position.legalMoves()[0]), "Not the guest's turn")
        XCTAssertEqual(guest.clocks!.black, 600)
        let message = host.playLocal(host.game.position.move(uci: "e2e4")!)!
        XCTAssertNil(host.playLocal(host.game.position.legalMoves()[0]))
        XCTAssertEqual(host.clocks!.white, 605)
        _ = guest.handle(message)
        _ = guest.handle(message)
        XCTAssertEqual(guest.clocks!.white, 605, "A repeated delivery adds nothing")
        // After a lost connection both clocks are still right.
        _ = guest.playLocal(guest.game.position.move(uci: "e7e5")!)
        pump(&host, &guest, toB: [host.greeting()], toA: [guest.greeting()])
        XCTAssertEqual(host.clocks!.black, 605)
        XCTAssertEqual(host.clocks!.white, 605)
        XCTAssertEqual(host.game, guest.game)
    }

    func testAClockCannotHoldMoreThanWasGivenOut() {
        var (host, guest) = pair(strict)
        let move = guest.game.position.move(uci: "e2e4")!, key = MatchEngine.hex(guest.game.position.making(move).key)
        XCTAssertEqual(guest.handle(.move(ply: 1, uci: "e2e4", key: key, revision: 0, clock: 9_999)).events, [.opponentMoved(move)])
        XCTAssertEqual(guest.clocks!.white, 605)
        // A copy of the match never changes the reader's own clock.
        play("e2e4", &host, &guest)
        _ = guest.playLocal(guest.game.position.move(uci: "e7e5")!)
        var copy = guest.snapshot
        copy.whiteClock = 1
        copy.blackClock = 9_999
        XCTAssertEqual(host.handle(.sync(copy)).events, [.synced])
        XCTAssertEqual(host.clocks!.white, 605)
        XCTAssertEqual(host.clocks!.black, 605)
    }

    func testAnOlderGuestStaysConnectedAndTheHostKeepsItsRules() throws {
        for features in [nil, ["chat"]] as [[String]?] {
            var host = MatchEngine(host: "Rowan", side: .white, rules: strict)
            // The older guest reads the hello, and answers with a snapshot that has no rules.
            guard case .hello(_, _, let sent?, _) = try wire(host.greeting(), as: OldMessage.self) else { return XCTFail("no hello") }
            XCTAssertEqual(host.handle(try wire(OldMessage.hello(version: 2, name: "Mira", snapshot: nil, features: features), as: LANMessage.self)).events, [.started])
            XCTAssertEqual(host.handle(try wire(OldMessage.sync(sent), as: LANMessage.self)).events, [], "The missing rules are no offence")
            XCTAssertFalse(host.peerKeepsRules)
            XCTAssertEqual(host.rules, strict)
            // Nobody gets an increment, because the older app cannot add its own.
            host.clocks = (590, 600)
            _ = host.playLocal(host.game.position.move(uci: "e2e4")!)
            XCTAssertEqual(host.clocks!.white, 590)
            // A move made while the connection was down still arrives.
            var later = sent
            later.moves = ["e2e4", "e7e5"]
            later.blackClock = 580
            XCTAssertEqual(host.handle(try wire(OldMessage.hello(version: 2, name: "Mira", snapshot: later, features: features), as: LANMessage.self)).events, [.synced])
            XCTAssertEqual(host.game.moves.count, 2)
            XCTAssertEqual(host.clocks!.black, 580)
            // Its takebacks are declined in a way it understands.
            XCTAssertEqual(host.handle(.undoRequest(ply: 2, count: 1)).replies, [.undoReply(accepted: false, ply: 2, count: 1)])
            later.revision = 1
            later.moves = ["e2e4"]
            XCTAssertEqual(host.handle(try wire(OldMessage.sync(later), as: LANMessage.self)).events, [.tamperingRefused])
            XCTAssertEqual(host.rules, strict)
        }
    }

    func testAnOlderHostIsJoinedWithEverythingAllowed() throws {
        var guest = MatchEngine(guest: "Mira")
        let old = OldSnapshot(matchID: UUID(), hostSide: .white, minutes: 10, startFEN: Position.start.fen, moves: ["e2e4", "e7e5"], revision: 1, whiteClock: 500, blackClock: 510)
        XCTAssertEqual(guest.handle(try wire(OldMessage.hello(version: 2, name: "Rowan", snapshot: old), as: LANMessage.self)).events, [.started])
        XCTAssertEqual(guest.rules, .open(minutes: 10))
        XCTAssertEqual(guest.clocks?.white, 500)
        XCTAssertNotNil(guest.requestUndo())
        var later = old
        later.moves += ["g1f3"]
        XCTAssertEqual(guest.handle(try wire(OldMessage.sync(later), as: LANMessage.self)).events, [.synced])
        XCTAssertEqual(guest.game.moves.count, 3)
    }
}

@MainActor
final class FairPlayAppTests: XCTestCase {
    private func app() throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let app = AppModel(settings: AppSettings(defaults: nil), archive: try ArchiveStore(folder: folder, seedSamples: false), quiet: true)
        app.analysesWhenQuiet = true
        return app
    }

    private func eventually(_ what: String, within seconds: Double = 12, line: UInt = #line, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), what, line: line)
    }

    private func connect(_ rules: MatchRules) async throws -> (host: AppModel, guest: AppModel) {
        let host = try app(), guest = try app(), code = MatchCode("GMB-4829KX")!
        host.lan.host(code: code, name: "Rowan", side: .white, rules: rules, advertise: false)
        await eventually("listener ready") { host.lan.port != nil }
        guest.lan.join(code: code, name: "Mira", endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: host.lan.port ?? 1)!), salt: host.lan.salt!)
        await eventually("both connected") { host.lan.state == .connected && guest.lan.state == .connected && host.opponent == .lan && guest.opponent == .lan }
        return (host, guest)
    }

    private func play(_ san: String, _ mover: AppModel, _ other: AppModel, line: UInt = #line) async {
        let count = mover.game.moves.count
        mover.play(mover.game.position.move(san: san)!)
        await eventually("\(san) arrives", line: line) { other.game.moves.count == count + 1 }
    }

    func testAStrictMatchLocksEveryAidUntilItIsOver() async throws {
        let (host, guest) = try await connect(strict)
        for app in [host, guest] {
            XCTAssertEqual(app.matchRules, strict)
            XCTAssertEqual(app.lockedRules, strict, "Both players see the same rules")
            XCTAssertTrue(app.isHintLocked && app.isEvaluationLocked && app.isUndoLocked)
        }
        await play("f3", host, guest)
        await play("e5", guest, host)
        XCTAssertTrue(host.isPlayersTurn)
        XCTAssertFalse(host.canHint)
        host.select(Squares.parse("g2"))
        host.requestHint()
        XCTAssertFalse(host.isFindingHint, "No search is started")
        XCTAssertEqual(host.selection, Squares.parse("g2"))
        // Even a hint that comes from somewhere else is not shown.
        let move = host.game.position.legalMoves()[0]
        let result = ChessAI(tableBits: 14).analyse(host.game.position, nodes: 2_000)!
        host.show(Hint(position: host.game.position, result: result))
        XCTAssertNil(host.hint)
        XCTAssertNil(host.board.arc)
        XCTAssertTrue(host.game.position.legalMoves().contains(move))

        XCTAssertFalse(host.canUndo || guest.canUndo)
        host.undo()
        guest.undo()
        try await Task.sleep(nanoseconds: 700_000_000)
        for app in [host, guest] {
            XCTAssertEqual(app.game.moves.count, 2, "Nothing was taken back")
            XCTAssertNil(app.lan.engine?.pendingUndo)
            XCTAssertNil(app.lan.engine?.sentUndo)
            XCTAssertNil(app.hint)
            XCTAssertEqual(app.evaluation.depth, 0, "The position was never evaluated")
            XCTAssertEqual(app.evaluationText, "Locked")
            XCTAssertEqual(app.summary(.evaluation), "Locked")
        }
        await play("g4", host, guest)
        await play("Qh4#", guest, host)
        for app in [host, guest] {
            XCTAssertTrue(app.game.isOver)
            XCTAssertFalse(app.isHintLocked || app.isEvaluationLocked)
            XCTAssertNil(app.lockedRules)
            XCTAssertEqual(app.evaluationText, "0–1")
            XCTAssertFalse(app.canUndo, "The result stands")
            app.openInReplay()
            XCTAssertEqual(app.tab, .replay)
            XCTAssertEqual(app.replay.timeline.count, 4)
        }
        // The archived game can be analysed and played on.
        XCTAssertNotNil(GameAnalysis.run(host.game))
        host.replay.jump(to: 2)
        host.replay.branch()
        XCTAssertEqual(host.opponent, .computer)
        XCTAssertNil(host.matchRules)
        XCTAssertTrue(host.canHint)
        await eventually("evaluation is back") { host.evaluation.depth > 0 }
        host.leaveMatch()
        guest.leaveMatch()
    }

    func testAllowedAidsWork() async throws {
        let (host, guest) = try await connect(MatchRules(minutes: 5, incrementSeconds: 2, hints: true, liveEval: true, allowTakebacks: true))
        XCTAssertFalse(host.isHintLocked || host.isEvaluationLocked || host.isUndoLocked)
        await eventually("live evaluation") { host.evaluation.depth > 0 && guest.evaluation.depth > 0 }
        host.requestHint()
        await eventually("hint") { host.hint != nil }
        await play("e4", host, guest)
        XCTAssertTrue(host.canUndo)
        host.undo()
        await eventually("the question") { guest.lan.engine?.pendingUndo != nil }
        guest.answerUndo(true)
        await eventually("taken back") { host.game.moves.isEmpty && guest.game.moves.isEmpty }
        host.leaveMatch()
        guest.leaveMatch()
    }

    func testEachRuleLocksOnlyItsOwnAid() throws {
        let app = try app()
        var game = Game()
        for san in ["e4", "e5"] { game.play(san: san) }
        for bits in 0..<8 {
            let rules = MatchRules(hints: bits & 1 > 0, liveEval: bits & 2 > 0, allowTakebacks: bits & 4 > 0)
            app.stage(game: game, opponent: .lan, evaluation: (55, 9, nil), rules: rules)
            XCTAssertEqual(app.canHint, rules.hints)
            XCTAssertEqual(app.evaluationText, rules.liveEval ? "+0.6" : "Locked")
            XCTAssertEqual(app.canUndo, rules.allowTakebacks)
        }
    }

    func testClocksWithIncrementStayEqualOnBothMacs() async throws {
        let (host, guest) = try await connect(MatchRules(minutes: 3, incrementSeconds: 2))
        XCTAssertEqual(host.clocks?.white, 180)
        await play("e4", host, guest)
        await play("c5", guest, host)
        await play("Nf3", host, guest)
        for app in [host, guest] {
            XCTAssertEqual(app.clocks!.white, 184, accuracy: 1e-6)
            XCTAssertEqual(app.clocks!.black, 182, accuracy: 1e-6)
        }
        host.leaveMatch()
        guest.leaveMatch()
    }

    func testLocalGamesAreUntouched() async throws {
        let app = try app()
        app.hostRules = strict
        for opponent in [Opponent.local, .computer] {
            app.start(opponent: opponent, side: .white, minutes: 5, rules: strict)
            XCTAssertNil(app.matchRules, "Rules belong to LAN matches")
            app.play(app.game.position.move(san: "e4")!)
            XCTAssertEqual(app.clocks?.white, 300, "No increment")
            XCTAssertTrue(app.canUndo)
            app.undo()
            XCTAssertTrue(app.canHint)
            XCTAssertNil(app.lockedRules)
            await eventually("evaluation") { app.evaluation.depth > 0 }
        }
    }

    func testLocksEndWithTheMatch() async throws {
        let (host, guest) = try await connect(strict)
        await play("e4", host, guest)
        guest.leaveMatch()
        await eventually("interruption") { host.interruption == .left }
        XCTAssertTrue(host.isEvaluationLocked && host.isHintLocked, "Undecided matches stay locked")
        host.continueAgainstComputer()
        XCTAssertFalse(host.isEvaluationLocked || host.isHintLocked || host.isUndoLocked)
        XCTAssertNil(host.matchRules)
        XCTAssertFalse(guest.isEvaluationLocked)
    }

    func testAnOlderGuestIsNamedAsUnlocked() async throws {
        let host = try app(), guest = try app(), code = MatchCode("GMB-4829KX")!
        guest.lan.greetsLikeOlderVersions = true
        host.lan.host(code: code, name: "Rowan", side: .white, rules: strict, advertise: false)
        await eventually("listener ready") { host.lan.port != nil }
        guest.lan.join(code: code, name: "Mira", endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: host.lan.port ?? 1)!), salt: host.lan.salt!)
        await eventually("connected") { host.opponent == .lan && host.lan.state == .connected }
        XCTAssertFalse(host.isKeptByPeer)
        XCTAssertTrue(host.notice?.contains("older version") == true)
        XCTAssertEqual(host.lockedRules?.timeControl, TimeControl(minutes: 10), "The clock is shown as it runs")
        XCTAssertTrue(host.isHintLocked && host.isEvaluationLocked && host.isUndoLocked)
        host.leaveMatch()
        guest.leaveMatch()
    }

    func testAMatchThatAnnouncedOtherRulesIsNotJoined() async throws {
        let host = try app(), guest = try app(), code = MatchCode("GMB-4829KX")!
        host.lan.host(code: code, name: "Rowan", side: .white, rules: .open(minutes: 10), advertise: false)
        await eventually("listener ready") { host.lan.port != nil }
        guest.lan.join(code: code, name: "Mira", endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: host.lan.port ?? 1)!), salt: host.lan.salt!, rules: strict)
        await eventually("refused") { if case .failed(let reason) = guest.lan.state { return reason.contains("rules") } else { return false } }
        XCTAssertEqual(guest.opponent, .computer)
        XCTAssertNil(guest.lan.engine)
        host.leaveMatch()
    }

    /// The real announcement on the network carries the rules.
    func testNearbyPlayersSeeTheRulesBeforeJoining() async throws {
        let host = LANSession(), guest = LANSession(), name = "Rules " + UUID().uuidString.prefix(8)
        host.host(name: name, side: .white, rules: strict)
        guest.startBrowsing()
        await eventually("found") { guest.nearby.contains { $0.name == name } }
        XCTAssertEqual(guest.nearby.first { $0.name == name }?.rules, strict)
        XCTAssertEqual(guest.nearby.first { $0.name == name }?.guestSide, .black)
        guest.stopBrowsing()
        host.leave()
    }

    func testTheHostChoosesTheRulesAndTheyAreFixedOnceOpen() async throws {
        let host = try app()
        XCTAssertEqual(host.hostRules, .standard)
        host.hostRules.timeControl = TimeControl(minutes: 15, increment: 10)
        host.lan.host(name: "Rowan", side: .white, rules: host.hostRules, advertise: false)
        host.hostRules = .open(minutes: nil)
        XCTAssertEqual(host.lan.engine?.rules, MatchRules(minutes: 15, incrementSeconds: 10))
        host.leaveMatch()
    }

    func testLockedLayoutsDrawInBothThemes() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        try RendererStore.shared.loadNow()
        for appearance in [NSAppearance.Name.darkAqua, .aqua] {
            for isOn in [false, true] {
                let model = try app(), size = CGSize(width: 1100, height: 720)
                model.stage(game: Game(), opponent: .lan, rules: strict)
                model.hud.setOn(isOn)
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: 0), size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: appearance)
                window.contentView = NSHostingView(rootView: RootView(model: model).environment(\.stillBoard, true).frame(width: size.width, height: size.height))
                for tab in AppTab.allCases {
                    model.tab = tab
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                }
                XCTAssertFalse(model.canHint || model.canUndo)
                model.lan.stopBrowsing()
                window.close()
            }
        }
    }
}
