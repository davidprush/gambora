import Foundation
import GamboraCore

public enum ClassicEra: String, CaseIterable, Codable, Identifiable, Sendable {
    case romantic, classical, modern, digital
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .romantic: return "Romantic, 1851–1858"
        case .classical: return "Classical, 1889–1925"
        case .modern: return "Modern, 1938–1985"
        case .digital: return "Digital, 1997–2023"
        }
    }
}

public enum ClassicTheme: String, CaseIterable, Codable, Identifiable, Sendable {
    case sacrifice, kingHunt, strategy, titleMatch
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .sacrifice: return "Sacrifice"
        case .kingHunt: return "King Hunt"
        case .strategy: return "Strategy"
        case .titleMatch: return "Title Match"
        }
    }
}

/// A famous game that comes with the app. It can be watched and branched from, but not changed or deleted.
public struct ClassicGame: Identifiable, Equatable, Sendable {
    /// A position worth jumping to.
    public struct Moment: Codable, Equatable, Identifiable, Sendable {
        /// Number of moves played by both sides when the position is reached.
        public let ply: Int
        public let san: String
        public let title: String
        public let note: String
        public var id: Int { ply }
        /// The move with its number, such as "18. Bd6" or "20… Ng4".
        public var label: String { "\((ply + 1) / 2)\(ply % 2 == 1 ? "." : "…") \(san)" }
    }

    /// The entry in classics.json. Players, date and moves come from the PGN file.
    struct Entry: Codable {
        let id: String, number: Int, file: String, name: String
        let short: [String]
        let era: ClassicEra
        let themes: [ClassicTheme]
        let ending: GameEnd
        let plies: Int
        let story: String
        let moments: [Moment]
    }

    public let id: UUID
    public let name: String
    public let white: String, black: String
    /// Family names, as in "Anderssen – Kieseritzky".
    public let players: String
    public let year: String
    public let event: String
    public let place: String
    public let opening: String
    public let eco: String
    public let era: ClassicEra
    public let themes: [ClassicTheme]
    /// How the game ended, which a PGN result alone does not say.
    public let ending: GameEnd
    public let result: String
    public let story: String
    public let moments: [Moment]
    public let pgn: String
    public let plyCount: Int

    public var moveCount: Int { (plyCount + 1) / 2 }
    public var ended: String {
        let who = result == "1-0" ? "White" : "Black"
        switch ending {
        case .checkmate: return "\(who) won by checkmate"
        case .timeout: return "\(who) won on time"
        default: return "\(who) won by resignation"
        }
    }

    init(_ entry: Entry, pgn: String) throws {
        let parsed = try PGN.parse(pgn)
        id = ClassicGame.id(entry.number)
        name = entry.name
        white = parsed.tag("White") ?? "White"
        black = parsed.tag("Black") ?? "Black"
        players = entry.short.joined(separator: " – ")
        year = String((parsed.tag("Date") ?? "").prefix(4))
        event = parsed.tag("Event") ?? ""
        place = parsed.tag("Site") ?? ""
        opening = parsed.tag("Opening") ?? ""
        eco = parsed.tag("ECO") ?? ""
        era = entry.era
        themes = entry.themes
        ending = entry.ending
        result = parsed.result
        story = entry.story
        moments = entry.moments
        self.pgn = pgn
        plyCount = entry.plies
    }

    static func id(_ number: Int) -> UUID { UUID(uuidString: String(format: "C1A551C0-0001-4000-8000-%012d", number))! }

    /// All moves, with the result and the way the game ended.
    public func game() throws -> Game {
        let parsed = try PGN.parse(pgn)
        var game = Game()
        for played in parsed.game.moves { game.play(played.move, adjudicates: false) }
        game.finish(ending, loser: result == "1-0" ? .black : .white)
        return game
    }

    /// The game in the form that the archive and the PGN export use.
    public func archived(id: UUID? = nil, date: Date = Date()) throws -> ArchivedGame {
        var copy = ArchivedGame(id: id ?? self.id, date: date, title: name, game: try game(), white: white, black: black, event: event)
        copy.pgn = pgn
        copy.opening = opening
        copy.result = result
        return copy
    }

    /// Looks for every word in the names, year, event, place, opening and themes. Accents and case do not matter.
    public func matches(_ search: String) -> Bool {
        let text = [name, white, black, players, year, event, place, opening, eco, themes.map(\.title).joined(separator: " ")].joined(separator: " ")
        return search.split(whereSeparator: \.isWhitespace).allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

public enum ClassicGames {
    public static let all: [ClassicGame] = {
        guard let folder else { return [] }
        return (try? load(folder)) ?? []
    }()

    static func load(_ folder: URL) throws -> [ClassicGame] {
        try JSONDecoder().decode([ClassicGame.Entry].self, from: Data(contentsOf: folder.appending(path: "classics.json"))).map {
            try ClassicGame($0, pgn: String(contentsOf: folder.appending(path: $0.file), encoding: .utf8))
        }
    }

    private final class Marker {}

    /// The app keeps the games in its Resources folder. A SwiftPM build has them in a bundle next to the program or the tests.
    /// Bundle.module is not used, because it would put the path of the build machine into the app.
    static let folder: URL? = {
        let own = Bundle(for: Marker.self)
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, own.resourceURL, own.bundleURL.deletingLastPathComponent()].compactMap { $0 }
        let bundle = "Gambora_GamboraReplay.bundle"
        return places.flatMap { [$0.appending(path: "Classics"), $0.appending(path: bundle + "/Contents/Resources/Classics"), $0.appending(path: bundle + "/Classics")] }
            .first { FileManager.default.fileExists(atPath: $0.appending(path: "classics.json").path) }
    }()
}
