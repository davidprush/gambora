import AppKit
import Foundation
import GamboraAI
import GamboraCore
@testable import GamboraReplay
@testable import GamboraUI
import SwiftUI
import XCTest

@MainActor
final class SparringFeatureTests: XCTestCase {
    private func temporaryArchive() throws -> (URL, ArchiveStore) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-sparring-\(UUID().uuidString)")
        return (dir, try ArchiveStore(folder: dir, seedSamples: false))
    }

    private func render(_ model: AppModel) throws -> Data {
        let view = Themed(mode: .dark, accent: .blue) {
            AIView(model: model, settings: model.settings)
        }
        .frame(width: 1440, height: 1000)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testSparringControlsAreHiddenAndUnreachable() throws {
        XCTAssertFalse(SparringFeature.isAvailable)
        let (dir, archive) = try temporaryArchive()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: nil)
        let model = AppModel(settings: settings, archive: archive, quiet: true)
        let view = AIView(model: model, settings: settings)
        var profile = model.activeProfile
        profile.recentSparringScores = [1, 1, 1]

        for enabled in [false, true] {
            // Even a direct in-memory change cannot expose the disabled feature.
            settings.values.sparring = SparringConfig(isEnabled: enabled, level: 1200, naturalPace: true)
            XCTAssertTrue(view.visibleSparringControls.isEmpty)
            XCTAssertTrue(AIView.sparringControls(config: settings.values.sparring, profile: profile).isEmpty)
            model.start(opponent: .computer, side: .white, minutes: 0)
            XCTAssertNil(model.activeSparringOpponent)
            XCTAssertFalse(model.sparringUsedInGame)
            XCTAssertEqual(model.tier, settings.values.tier)
        }

        let retained: [AIView.SparringControl] = [.modeSwitch, .level, .pace, .fallbackNotice, .adaptiveSuggestion]
        XCTAssertEqual(AIView.sparringControls(config: settings.values.sparring, profile: profile, available: true), retained,
                       "The retained controls remain available to a future enabled build")
        XCTAssertEqual(AIView.sparringControls(config: SparringConfig(), profile: profile, available: true), [.modeSwitch])

        let parent = PlayerProfile(nickname: "Parent", avatar: "P", sparringLevel: 1400)
        XCTAssertEqual(LearnView.profileCaption(parent), "Player")
        XCTAssertEqual(LearnView.profileCaption(parent, sparringAvailable: true), "Player · Sparring ≈1400")
        XCTAssertNil(profile.adaptiveSuggestion)
    }

    func testLegacySavedSparringPreferenceLoadsAsClassic() throws {
        let name = "gambora-sparring-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let (dir, archive) = try temporaryArchive()
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacy = #"{"theme":"dark","tier":3,"playerName":"Legacy","sparring":{"isEnabled":true,"level":1400,"naturalPace":false}}"#
        defaults.set(Data(legacy.utf8), forKey: AppSettings.key)
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.values.sparring.isEnabled)
        XCTAssertEqual(settings.values.sparring.level, 1400)
        XCTAssertFalse(settings.values.sparring.naturalPace)
        XCTAssertEqual(settings.values.theme, .dark)
        XCTAssertEqual(settings.values.tier, .club)
        XCTAssertEqual(settings.values.playerName, "Legacy")

        let model = AppModel(settings: settings, archive: archive, quiet: true)
        XCTAssertNil(model.activeSparringOpponent)
        model.start(opponent: .computer, side: .white, minutes: 0)
        XCTAssertEqual(model.opponent, .computer)
        XCTAssertEqual(model.tier, .club)
        XCTAssertNil(model.activeSparringOpponent)
        XCTAssertFalse(model.sparringUsedInGame)
        XCTAssertTrue(AIView(model: model, settings: settings).visibleSparringControls.isEmpty)

        // Saving keeps the existing key set and writes the effective Classic value.
        settings.values.sparring.isEnabled = true
        let saved = try XCTUnwrap(defaults.data(forKey: AppSettings.key))
        let savedJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        let defaultJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences())) as? [String: Any])
        XCTAssertEqual(Set(savedJSON.keys), Set(defaultJSON.keys))
        let savedSparring = try XCTUnwrap(savedJSON["sparring"] as? [String: Any])
        XCTAssertEqual(savedSparring["isEnabled"] as? Bool, false)
        XCTAssertEqual(Set(savedSparring.keys), Set(["isEnabled", "level", "naturalPace"]))
        XCTAssertFalse(AppSettings(defaults: defaults).values.sparring.isEnabled)

        for malformed in [#"{"isEnabled":"yes"}"#, #"{"level":1200}"#, "null", "42"] {
            let json = "{\"playerName\":\"Kept\",\"sparring\":\(malformed)}"
            let decoded = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
            XCTAssertFalse(decoded.sparring.isEnabled)
            XCTAssertEqual(decoded.playerName, "Kept")
        }
    }

    func testDisabledSparringRecordsNoStatsAndOffersNoSuggestions() throws {
        let (dir, archive) = try temporaryArchive()
        defer { try? FileManager.default.removeItem(at: dir) }

        var db = ProfileDatabase.initial()
        db.profiles[0].recentSparringScores = [1, 1, 1]
        try JSONEncoder().encode(db).write(to: dir.appending(path: "profiles.json"))

        let settings = AppSettings(defaults: nil)
        settings.values.sparring.isEnabled = true
        settings.values.coachMode = .off
        let model = AppModel(settings: settings, archive: archive, quiet: true)
        let id = model.activeProfile.id
        model.start(opponent: .computer, side: .white, minutes: 0)

        model.play(try XCTUnwrap(model.game.position.move(san: "e4")))
        XCTAssertEqual(model.game.moves.count, 1)
        XCTAssertNil(model.activeSparringOpponent)
        model.resign()

        model.profiles.recordSparringResult(profileID: id, score: 1)
        model.profiles.applySparringLevel(profileID: id, level: 1800)
        model.acceptAdaptiveSuggestion()

        XCTAssertNil(model.activeProfile.adaptiveSuggestion)
        XCTAssertNil(model.profiles.activeProfile.adaptiveSuggestion)
        XCTAssertEqual(model.profiles.activeProfile.recentSparringScores, [1, 1, 1])
        XCTAssertEqual(model.profiles.activeProfile.sparringLevel, db.profiles[0].sparringLevel)
        XCTAssertEqual(settings.values.sparring.level, 1000)
    }

    func testAIScreenRendersIdenticallyWithLegacySparringEnabled() throws {
        let (dir, archive) = try temporaryArchive()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AppSettings(defaults: nil)
        let model = AppModel(settings: settings, archive: archive, quiet: true)
        let classic = try render(model)
        settings.values.sparring = SparringConfig(isEnabled: true, level: 1800, naturalPace: true)
        let legacy = try render(model)
        XCTAssertGreaterThan(classic.count, 1000)
        XCTAssertEqual(classic, legacy)
    }
}
