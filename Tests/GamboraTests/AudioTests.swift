import XCTest
@testable import GamboraAudio
@testable import GamboraCore
@testable import GamboraRenderer
@testable import GamboraReplay
@testable import GamboraUI

@MainActor
final class AudioTests: XCTestCase {
    private func peak(_ samples: [Float]) -> Float { samples.map { abs($0) }.max() ?? 0 }

    /// Cosine likeness of two sounds: 1 for the same wave, near 0 for unrelated ones.
    private func likeness(_ a: [Float], _ b: [Float]) -> Float {
        let dot = zip(a, b).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        let power = { (s: [Float]) in s.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot() }
        return abs(dot) / (power(a) * power(b))
    }

    // MARK: Samples

    func testEverySoundOfEveryProfileIsClean() {
        for profile in SoundProfile.allCases {
            for event in SoundEvent.allCases {
                let samples = SoundSynth.samples(event, profile), name = "\(profile) \(event)"
                XCTAssertGreaterThan(samples.count, 400, name)
                XCTAssertLessThan(Double(samples.count) / SoundSynth.sampleRate, 6, name)
                XCTAssertTrue(samples.allSatisfy(\.isFinite), name)
                XCTAssertLessThanOrEqual(peak(samples), 1, name)
                XCTAssertGreaterThan(peak(samples), 0.01, name)
                // A sound that starts or stops with a jump would click.
                XCTAssertLessThan(abs(samples.first!), 0.05, name)
                XCTAssertLessThan(abs(samples.last!), 0.01, name)
                XCTAssertEqual(samples, SoundSynth.samples(event, profile), "\(name) is the same every time")
            }
        }
    }

    func testProfilesAndEventsSoundDifferent() {
        for event in SoundEvent.allCases {
            let all = SoundProfile.allCases.map { SoundSynth.samples(event, $0) }
            for (a, b) in [(0, 1), (0, 2), (1, 2)] { XCTAssertLessThan(likeness(all[a], all[b]), 0.9, "\(event) \(a) \(b)") }
        }
        for profile in SoundProfile.allCases {
            let all = SoundEvent.allCases.map { SoundSynth.samples($0, profile) }
            for a in all.indices { for b in all.indices where a < b { XCTAssertNotEqual(all[a], all[b], "\(profile) \(a) \(b)") } }
        }
    }

    // MARK: Volume

    func testMainAndGroupVolumeScaleTheSamples() {
        for category in SoundCategory.allCases {
            let event = SoundEvent.allCases.first { $0.category == category }!
            var settings = SoundSettings()
            settings.volume = 1
            settings[category] = SoundChannel(volume: 1)
            let full = SoundSynth.samples(event, settings)
            XCTAssertEqual(full, SoundSynth.samples(event, .wood))
            settings.volume = 0.5
            settings[category].volume = 0.5
            XCTAssertEqual(settings.level(category), 0.25, accuracy: 1e-9)
            XCTAssertEqual(settings.gain(category), 0.0625, accuracy: 1e-6)
            XCTAssertEqual(peak(SoundSynth.samples(event, settings)), peak(full) * 0.0625, accuracy: 1e-5)
            settings[category].isOn = false
            XCTAssertEqual(peak(SoundSynth.samples(event, settings)), 0)
            for other in SoundCategory.allCases where other != category { XCTAssertGreaterThan(settings.gain(other), 0) }
            settings[category].isOn = true
            settings.isOn = false
            XCTAssertTrue(SoundCategory.allCases.allSatisfy { settings.gain($0) == 0 })
        }
        var odd = SoundSettings()
        odd.volume = .nan
        XCTAssertEqual(odd.gain(.board), 0)
        odd.volume = 7
        odd.board.volume = 3
        XCTAssertEqual(odd.gain(.board), 1)
    }

    func testEverySoundHasAGroup() {
        let groups = Dictionary(grouping: SoundEvent.allCases, by: \.category)
        XCTAssertEqual(Set(groups[.board]!), [.move, .capture, .castle, .promotion])
        XCTAssertEqual(Set(groups[.alerts]!), [.check, .checkmate, .draw, .gameStart])
        XCTAssertEqual(groups[.clock], [.tick])
        XCTAssertEqual(Set(groups[.cues]!), [.select, .illegal])
    }

    // MARK: Stereo

    func testStereoPlacementFollowsTheFilesAndFlips() {
        let white = (0..<8).map { SoundStage.pan(file: $0, blackAtBottom: false) }
        let black = (0..<8).map { SoundStage.pan(file: $0, blackAtBottom: true) }
        XCTAssertEqual(white[0], -SoundStage.width, accuracy: 1e-9)
        XCTAssertEqual(white[7], SoundStage.width, accuracy: 1e-9)
        for file in 0..<7 {
            XCTAssertLessThan(white[file], white[file + 1])
            XCTAssertGreaterThan(black[file], black[file + 1])
        }
        for file in 0..<8 {
            XCTAssertEqual(white[file], -black[file], accuracy: 1e-9)
            XCTAssertEqual(white[file], -white[7 - file], accuracy: 1e-9)
        }
        for yaw in stride(from: -7.0, to: 7, by: 0.1) {
            for square in 0..<64 { XCTAssertLessThanOrEqual(abs(SoundStage.pan(file: square % 8, rank: square / 8, yaw: yaw)), SoundStage.width) }
        }
    }

    func testStereoPlacementMatchesThePicture() {
        let board = BoardController(), size = CGSize(width: 1200, height: 800)
        for black in [false, true] {
            board.face(black ? .black : .white, animated: false)
            for preset in [black ? .black : .white, .overhead, .cinematic, .free] as [CameraPreset] {
                board.select(preset, animated: false)
                for square in 0..<64 {
                    let x = board.frame(of: square, in: size).midX - 600, pan = board.pan(of: square)
                    if abs(x) > 60, abs(pan) > 0.02 { XCTAssertEqual(x > 0, pan > 0, "\(preset) \(Squares.name(square))") }
                }
            }
        }
    }

    // MARK: Player

    func testPlayerAppliesSettings() {
        let player = SoundPlayer(isSilent: true)
        var heard: [SoundCue] = []
        player.onSound = { heard.append($0) }
        player.play(events: [.capture, .check], pan: 0.3)
        XCTAssertEqual(heard.map(\.event), [.capture, .check])
        XCTAssertEqual(heard.map(\.pan), [0.3, 0], "a bell comes from the middle")
        XCTAssertEqual(heard.map(\.gain), [player.settings.gain(.board), player.settings.gain(.alerts)])
        heard = []
        player.settings.isSpatial = false
        player.settings.alerts.isOn = false
        player.play(events: [.capture, .check], pan: 0.3)
        XCTAssertEqual(heard.map(\.event), [.capture])
        XCTAssertEqual(heard.map(\.pan), [0])
        heard = []
        player.settings.isOn = false
        SoundEvent.allCases.forEach { player.play($0) }
        player.playReplay([.move])
        player.preview()
        SoundCategory.allCases.forEach { player.preview($0) }
        XCTAssertTrue(heard.isEmpty)
    }

    func testPreviewsUseTheirOwnGroup() {
        let player = SoundPlayer(isSilent: true)
        var heard: [SoundCue] = []
        player.onSound = { heard.append($0) }
        for category in SoundCategory.allCases {
            heard = []
            player.settings[category].volume = 0.4
            player.preview(category)
            XCTAssertFalse(heard.isEmpty)
            XCTAssertTrue(heard.allSatisfy { $0.event.category == category && $0.gain == player.settings.gain(category) })
        }
        heard = []
        player.preview()
        XCTAssertEqual(heard.map(\.event), [.move, .capture, .check])
    }

    func testFastScrubbingDoesNotStackSounds() {
        let player = SoundPlayer(isSilent: true)
        var heard: [SoundCue] = []
        player.onSound = { heard.append($0) }
        // 100 moves in one second.
        for step in 0..<100 { player.playReplay([.capture, .check], now: 50 + Double(step) * 0.01) }
        XCTAssertLessThanOrEqual(heard.count, 11)
        XCTAssertGreaterThanOrEqual(heard.count, 5)
        XCTAssertEqual(heard.filter { $0.event == .check }.count, 1, "only the first, unhurried step rings")
        XCTAssertTrue(heard.allSatisfy { $0.gain == player.settings.gain(.cues) })
        heard = []
        for step in 0..<5 { player.playReplay([.capture, .check], now: 60 + Double(step) * 0.5) }
        XCTAssertEqual(heard.count, 10)
        var gate = ReplaySoundGate()
        XCTAssertEqual([0, 0.05, 0.12, 0.2, 0.5].map { gate.step(at: $0) }, [.full, .silent, .brief, .silent, .full])
    }

    /// With no output device this must do nothing, and with one it must not fail.
    func testRealOutputIsSafeEverywhere() async throws {
        let player = SoundPlayer()
        player.settings.volume = 0.02
        for _ in 0..<4 { SoundEvent.allCases.forEach { player.play($0, pan: -0.4) } }
        player.settings.isOn = false
        player.settings.isOn = true
        player.preview()
        try await Task.sleep(for: .milliseconds(400))
    }

    // MARK: Settings

    func testDefaultsAndReset() throws {
        let fresh = SoundSettings()
        XCTAssertTrue(fresh.isOn && fresh.isSpatial && SoundCategory.allCases.allSatisfy { fresh[$0].isOn })
        XCTAssertEqual(fresh.profile, .wood)
        XCTAssertEqual(fresh.volume, 0.75)
        let name = "gambora-audio-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.values.audio.profile = .slate
        settings.values.audio.volume = 0.3
        settings.values.audio.isSpatial = false
        settings.values.audio.clock = SoundChannel(isOn: false, volume: 0.1)
        settings.values.pieces = .crystal
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.values.audio, settings.values.audio, "the choice survives a restart")
        again.resetAudio()
        XCTAssertEqual(again.values.audio, SoundSettings())
        XCTAssertEqual(again.values.pieces, .crystal, "other settings stay")
        XCTAssertEqual(AppSettings(defaults: defaults).values.audio, SoundSettings())
    }

    func testSettingsOfVersionOneAreRead() throws {
        func read(_ json: String) throws -> SoundSettings { try JSONDecoder().decode(Preferences.self, from: Data(json.utf8)).audio }
        XCTAssertEqual(try read(#"{"volume":0.7,"clack":true,"chime":true}"#), SoundSettings())
        let quiet = try read(#"{"volume":0.2,"clack":true,"chime":false}"#)
        XCTAssertEqual(quiet.volume, 0.2)
        XCTAssertTrue(quiet.isOn && quiet.board.isOn && !quiet.alerts.isOn)
        XCTAssertFalse(try read(#"{"volume":0.2,"clack":false,"chime":false}"#).isOn)
        XCTAssertEqual(try read(#"{"audio":{"profile":"future","volume":0.5}}"#).profile, .wood)
        XCTAssertEqual(try read(#"{"audio":{"profile":"future","volume":0.5}}"#).volume, 0.5)
    }

    // MARK: Moves

    func testMovesChooseTheirSounds() {
        func last(_ line: String, from fen: String? = nil) -> [SoundEvent] {
            var game = Game(start: fen.flatMap(Position.init(fen:)) ?? .start)
            for san in line.split(separator: " ") { XCTAssertTrue(game.play(san: String(san)), "\(san)") }
            return SoundEvent.sounds(for: game.moves.last!, ending: game.outcome)
        }
        XCTAssertEqual(last("e4"), [.move])
        XCTAssertEqual(last("e4 d5 exd5"), [.capture])
        XCTAssertEqual(last("e4 e5 Nf3 Nc6 Bc4 Bc5 O-O"), [.castle])
        XCTAssertEqual(last("e4 f5 Qh5+"), [.move, .check])
        XCTAssertEqual(last("f3 e5 g4 Qh4#"), [.move, .checkmate])
        XCTAssertEqual(last("a8=Q", from: "8/P7/8/8/8/7k/8/K7 w - - 0 1"), [.move, .promotion])
        XCTAssertEqual(last("Qb6", from: "k7/8/8/1Q6/8/8/8/K7 w - - 0 1"), [.move, .draw])
    }

    func testClockTicksOncePerSecondUnderTen() {
        XCTAssertFalse(AppModel.ticks(from: 30.2, to: 29.9))
        XCTAssertFalse(AppModel.ticks(from: 9.5, to: 9.3))
        XCTAssertTrue(AppModel.ticks(from: 9.05, to: 8.95))
        var count = 0
        for step in 0..<400 where AppModel.ticks(from: 20 - Double(step) * 0.05, to: 20 - Double(step + 1) * 0.05) { count += 1 }
        XCTAssertTrue((9...10).contains(count), "\(count)")
    }
}
