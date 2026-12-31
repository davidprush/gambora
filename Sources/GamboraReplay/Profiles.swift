import Foundation
import GamboraAI
import GamboraCore

public enum AchievementID: String, CaseIterable, Codable, Identifiable, Sendable {
    case safeKing
    case doubleTrouble
    case secondLook
    case classicExplorer
    case firstFamilyGame

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .safeKing: return "Safe king"
        case .doubleTrouble: return "Double trouble"
        case .secondLook: return "Second look"
        case .classicExplorer: return "Classic explorer"
        case .firstFamilyGame: return "Played together"
        }
    }

    public var detail: String {
        switch self {
        case .safeKing: return "Castled for the first time"
        case .doubleTrouble: return "Solved a fork puzzle"
        case .secondLook: return "Retried a move from a finished game"
        case .classicExplorer: return "Solved 5 puzzles from the Classics"
        case .firstFamilyGame: return "Finished a Pass & Play game together"
        }
    }

    public var symbol: String {
        switch self {
        case .safeKing: return "♜"
        case .doubleTrouble: return "♞"
        case .secondLook: return "✓"
        case .classicExplorer: return "★"
        case .firstFamilyGame: return "♟"
        }
    }
}

/// Local player profile. Uses generic nicknames and built-in avatars; never leaves the Mac.
public struct PlayerProfile: Codable, Identifiable, Equatable, Sendable {
    public static let maxProfiles = 4
    public static let builtInAvatars = ["E", "P", "♞", "♜", "♛", "★"]

    public var id: UUID
    public var nickname: String
    public var avatar: String
    public var isLearner: Bool
    public var coachDefault: CoachMode
    public var sparringLevel: Int
    /// Scores (1.0 win, 0.5 draw, 0.0 loss) from completed, unassisted Sparring games.
    public var recentSparringScores: [Double]
    public var gamesFinished: Int
    public var gamesReviewed: Int
    public var solvedPuzzleIDs: Set<String>
    public var achievements: Set<AchievementID>
    /// Added in 1.5.0: optional per-profile kid-friendly presentation mode (never changes rules or engine strength).
    public var kidFriendly: Bool?

    public var isKidFriendly: Bool { kidFriendly ?? false }

    public init(
        id: UUID = UUID(),
        nickname: String,
        avatar: String,
        isLearner: Bool = false,
        coachDefault: CoachMode = .off,
        sparringLevel: Int = 1000,
        kidFriendly: Bool? = nil
    ) {
        self.id = id
        self.nickname = nickname
        self.avatar = avatar
        self.isLearner = isLearner
        self.coachDefault = coachDefault
        self.sparringLevel = SparringConfig.clampedLevel(sparringLevel)
        recentSparringScores = []
        gamesFinished = 0
        gamesReviewed = 0
        solvedPuzzleIDs = []
        achievements = []
        self.kidFriendly = kidFriendly
    }

    public var puzzlesSolved: Int { solvedPuzzleIDs.count }

    public var classicPuzzlesSolved: Int {
        solvedPuzzleIDs.filter { $0.hasPrefix("classic-") }.count
    }

    public var adaptiveSuggestion: AdaptiveSuggestion? {
        suggestionForSparring(featureAvailable: SparringFeature.isAvailable)
    }

    package func suggestionForSparring(featureAvailable: Bool) -> AdaptiveSuggestion? {
        guard featureAvailable else { return nil }
        return AdaptiveSuggestion.evaluate(currentLevel: sparringLevel, recentScores: recentSparringScores)
    }
}

/// Head-to-head summary between two local profiles.
public struct FamilyRecord: Codable, Equatable, Sendable {
    public var gamesPlayed: Int = 0
    public var draws: Int = 0
    public var winsByProfileID: [String: Int] = [:]
    public var sharedReviewsCompleted: Int = 0
    public var sharedReviewGoal: Int = 5

    public init() {}

    public func wins(for id: UUID) -> Int { winsByProfileID[id.uuidString] ?? 0 }
}

public struct ProfileDatabase: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var activeProfileID: UUID
    public var profiles: [PlayerProfile]
    public var family: FamilyRecord

    public static func initial() -> ProfileDatabase {
        let explorer = PlayerProfile(nickname: "Explorer", avatar: "E", isLearner: true, coachDefault: .guided, sparringLevel: 800)
        let parent = PlayerProfile(nickname: "Parent", avatar: "P", isLearner: false, coachDefault: .off, sparringLevel: 1400)
        return ProfileDatabase(activeProfileID: explorer.id, profiles: [explorer, parent], family: FamilyRecord())
    }
}

/// Atomic local store for family profiles with corrupt-file recovery and pre-migration backup.
public final class ProfileStore {
    public enum StoreError: Error, Equatable {
        case emptyNickname
        case duplicateNickname
        case limitReached
        case cannotDeleteLastProfile
    }

    public let fileURL: URL
    public private(set) var db: ProfileDatabase

    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "Gambora/profiles.json")
    }

    public init(fileURL: URL = ProfileStore.defaultURL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode(ProfileDatabase.self, from: data), !decoded.profiles.isEmpty {
                db = decoded
            } else {
                // Corrupt file recovery: preserve a backup copy and reset cleanly.
                let backup = fileURL.appendingPathExtension("corrupt.bak")
                try? data.write(to: backup, options: .atomic)
                db = ProfileDatabase.initial()
                try? persist()
            }
        } else {
            db = ProfileDatabase.initial()
            try? persist()
        }
    }

    public var activeProfile: PlayerProfile {
        db.profiles.first { $0.id == db.activeProfileID } ?? db.profiles[0]
    }

    public func selectActive(_ id: UUID) throws {
        guard db.profiles.contains(where: { $0.id == id }) else { return }
        db.activeProfileID = id
        try persist()
    }

    @discardableResult
    public func addProfile(nickname: String, avatar: String = "♞", isLearner: Bool = false) throws -> PlayerProfile {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyNickname }
        guard db.profiles.count < PlayerProfile.maxProfiles else { throw StoreError.limitReached }
        guard !db.profiles.contains(where: { $0.nickname.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            throw StoreError.duplicateNickname
        }
        let profile = PlayerProfile(nickname: trimmed, avatar: avatar, isLearner: isLearner, coachDefault: isLearner ? .guided : .off)
        db.profiles.append(profile)
        try persist()
        return profile
    }

    public func rename(id: UUID, to nickname: String, avatar: String? = nil) throws {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyNickname }
        guard !db.profiles.contains(where: { $0.id != id && $0.nickname.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            throw StoreError.duplicateNickname
        }
        guard let idx = db.profiles.firstIndex(where: { $0.id == id }) else { return }
        db.profiles[idx].nickname = trimmed
        if let avatar { db.profiles[idx].avatar = avatar }
        try persist()
    }

    public func deleteProfile(id: UUID) throws {
        guard db.profiles.count > 1 else { throw StoreError.cannotDeleteLastProfile }
        db.profiles.removeAll { $0.id == id }
        if db.activeProfileID == id {
            db.activeProfileID = db.profiles[0].id
        }
        try persist()
    }

    public func recordPuzzleSolved(profileID: UUID, puzzle: ChessPuzzle) {
        guard let idx = db.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        db.profiles[idx].solvedPuzzleIDs.insert(puzzle.id)
        if puzzle.theme == .fork { db.profiles[idx].achievements.insert(.doubleTrouble) }
        if db.profiles[idx].classicPuzzlesSolved >= 5 { db.profiles[idx].achievements.insert(.classicExplorer) }
        try? persist()
    }

    public func unlock(_ achievement: AchievementID, for profileID: UUID) {
        guard let idx = db.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        guard !db.profiles[idx].achievements.contains(achievement) else { return }
        db.profiles[idx].achievements.insert(achievement)
        try? persist()
    }

    public func recordReview(for profileID: UUID, shared: Bool = false) {
        guard let idx = db.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        db.profiles[idx].gamesReviewed += 1
        if shared { db.family.sharedReviewsCompleted += 1 }
        try? persist()
    }

    public func recordFinishedGame(whiteID: UUID?, blackID: UUID?, winner: String?, isFamilyPassPlay: Bool) {
        for pid in [whiteID, blackID].compactMap({ $0 }) {
            if let idx = db.profiles.firstIndex(where: { $0.id == pid }) {
                db.profiles[idx].gamesFinished += 1
                if isFamilyPassPlay { db.profiles[idx].achievements.insert(.firstFamilyGame) }
            }
        }
        if isFamilyPassPlay {
            db.family.gamesPlayed += 1
            if winner == "1-0", let w = whiteID {
                db.family.winsByProfileID[w.uuidString, default: 0] += 1
            } else if winner == "0-1", let b = blackID {
                db.family.winsByProfileID[b.uuidString, default: 0] += 1
            } else {
                db.family.draws += 1
            }
        }
        try? persist()
    }

    public func recordSparringResult(profileID: UUID, score: Double) {
        recordSparringResult(profileID: profileID, score: score, featureAvailable: SparringFeature.isAvailable)
    }

    func recordSparringResult(profileID: UUID, score: Double, featureAvailable: Bool) {
        guard featureAvailable else { return }
        guard let idx = db.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        db.profiles[idx].recentSparringScores.append(score)
        if db.profiles[idx].recentSparringScores.count > 6 {
            db.profiles[idx].recentSparringScores.removeFirst()
        }
        try? persist()
    }

    public func applySparringLevel(profileID: UUID, level: Int) {
        applySparringLevel(profileID: profileID, level: level, featureAvailable: SparringFeature.isAvailable)
    }

    func applySparringLevel(profileID: UUID, level: Int, featureAvailable: Bool) {
        guard featureAvailable else { return }
        guard let idx = db.profiles.firstIndex(where: { $0.id == profileID }) else { return }
        db.profiles[idx].sparringLevel = SparringConfig.clampedLevel(level)
        db.profiles[idx].recentSparringScores.removeAll()
        try? persist()
    }

    private func persist() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(db)
        try data.write(to: fileURL, options: .atomic)
    }
}


/// Optional handicap auto-balancing suggestion after a family series. Applied only when accepted.
public struct HandicapSuggestion: Equatable, Sendable {
    public let recommendedOdds: OddsConfig
    public let summary: String
    public let reason: String

    public init(recommendedOdds: OddsConfig, summary: String, reason: String) {
        self.recommendedOdds = recommendedOdds
        self.summary = summary
        self.reason = reason
    }
}

public enum HandicapAdvisor {
    private static let ladder: [OddsKind] = [.equal, .pawnF, .knightQ, .rookQ]

    /// Analyses recent finished games between two profiles and suggests an adjustment if one side dominates.
    public static func suggest(recentGames: [ArchivedGame], whiteProfileID: UUID, blackProfileID: UUID) -> HandicapSuggestion? {
        let series = recentGames
            .filter { !$0.isSample && (($0.whiteProfileID == whiteProfileID && $0.blackProfileID == blackProfileID) || ($0.whiteProfileID == blackProfileID && $0.blackProfileID == whiteProfileID)) }
            .sorted { $0.date > $1.date }
            .prefix(6)
        guard series.count >= 3 else { return nil }

        var whiteWins = 0.0
        var blackWins = 0.0
        for g in series {
            let whiteIsFirst = (g.whiteProfileID == whiteProfileID)
            switch g.result {
            case "1-0":
                if whiteIsFirst { whiteWins += 1 } else { blackWins += 1 }
            case "0-1":
                if whiteIsFirst { blackWins += 1 } else { whiteWins += 1 }
            case "1/2-1/2":
                whiteWins += 0.5; blackWins += 0.5
            default: break
            }
        }
        let total = Double(series.count)
        let latestOdds = series.first?.odds ?? OddsConfig()
        let currentKind = latestOdds.kind
        let currentIdx = ladder.firstIndex(of: currentKind) ?? 0

        if whiteWins / total >= 0.75 {
            if currentKind != .equal && latestOdds.giver == .black {
                let next = ladder[max(0, currentIdx - 1)]
                let cfg = OddsConfig(kind: next, giver: .black)
                return HandicapSuggestion(recommendedOdds: cfg, summary: "Ease odds to \(next.title)", reason: "Recent series is \(Int(whiteWins))–\(Int(blackWins)); stepping odds down keeps games close.")
            } else if currentIdx + 1 < ladder.count {
                let next = ladder[currentIdx + 1]
                let cfg = OddsConfig(kind: next, giver: .white)
                return HandicapSuggestion(recommendedOdds: cfg, summary: "Try \(next.title) (White gives odds)", reason: "White won \(Int(whiteWins)) of the last \(series.count) games.")
            }
        } else if blackWins / total >= 0.75 {
            if currentKind != .equal && latestOdds.giver == .white {
                let next = ladder[max(0, currentIdx - 1)]
                let cfg = OddsConfig(kind: next, giver: .white)
                return HandicapSuggestion(recommendedOdds: cfg, summary: "Ease odds to \(next.title)", reason: "Recent series is \(Int(blackWins))–\(Int(whiteWins)); stepping odds down keeps games close.")
            } else if currentIdx + 1 < ladder.count {
                let next = ladder[currentIdx + 1]
                let cfg = OddsConfig(kind: next, giver: .black)
                return HandicapSuggestion(recommendedOdds: cfg, summary: "Try \(next.title) (Black gives odds)", reason: "Black won \(Int(blackWins)) of the last \(series.count) games.")
            }
        }
        return nil
    }
}

public extension ProfileStore {
    /// Enables or disables per-profile kid-friendly presentation mode.
    func setKidFriendly(_ enabled: Bool, for id: UUID) {
        guard let idx = db.profiles.firstIndex(where: { $0.id == id }) else { return }
        db.profiles[idx].kidFriendly = enabled
        if enabled && db.profiles[idx].coachDefault == .off {
            db.profiles[idx].coachDefault = .guided
        }
        try? persist()
    }
}
