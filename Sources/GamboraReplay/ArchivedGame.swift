import Foundation
import GamboraAI
import GamboraCore

/// A finished or sample game: PGN text plus a few numbers. Typically one to four kilobytes, never video.
public struct ArchivedGame: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    /// List title, such as the opponent.
    public var title: String
    public var opening: String
    public var result: String
    public var pgn: String
    public var analysis: GameAnalysis?
    public var isSample: Bool

    public init(id: UUID = UUID(), date: Date = Date(), title: String, game: Game, white: String, black: String,
                event: String = "Casual game", analysis: GameAnalysis? = nil, isSample: Bool = false) {
        self.id = id
        self.date = date
        self.title = title
        opening = Openings.name(for: game)
        result = game.outcome?.score ?? "*"
        self.analysis = analysis
        self.isSample = isSample
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy.MM.dd"
        pgn = PGN.export(game, tags: [("Event", event), ("Date", formatter.string(from: date)), ("White", white), ("Black", black),
                                      ("Opening", opening), ("Termination", game.outcome?.reason.title ?? "Unfinished")])
    }

    /// Wraps imported PGN text after checking that every move is legal.
    public init(importing text: String, date: Date = Date()) throws {
        let parsed = try PGN.parse(text)
        let white = parsed.tag("White") ?? "White", black = parsed.tag("Black") ?? "Black"
        self.init(date: date, title: "\(white) – \(black)", game: parsed.game, white: white, black: black, event: parsed.tag("Event") ?? "Imported game")
        result = parsed.result
    }

    public func game() throws -> Game { try PGN.parse(pgn).game }
    public var byteCount: Int { (try? ArchiveStore.encoder.encode(self).count) ?? pgn.utf8.count }
}

/// One JSON file per game in a folder.
public final class ArchiveStore {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public let folder: URL
    public private(set) var games: [ArchivedGame] = []

    public static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Gambora/Archive", directoryHint: .isDirectory)
    }

    /// Opens the folder and, on first use, fills it with the sample games.
    public init(folder: URL = ArchiveStore.defaultFolder, seedSamples: Bool = true) throws {
        self.folder = folder
        let isNew = !FileManager.default.fileExists(atPath: folder.path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if isNew, seedSamples { for game in SampleGames.all { try write(game) } }
        reload()
    }

    public func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        games = files.filter { $0.pathExtension == "json" }
            .compactMap { try? ArchiveStore.decoder.decode(ArchivedGame.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.id.uuidString < $1.id.uuidString }
    }

    private func url(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }

    private func write(_ game: ArchivedGame) throws {
        try ArchiveStore.encoder.encode(game).write(to: url(game.id), options: .atomic)
    }

    /// Adds a game, or replaces the copy with the same id.
    public func save(_ game: ArchivedGame) throws {
        try write(game)
        reload()
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: url(id))
        reload()
    }
}

public enum Openings {
    /// Longest matching line wins.
    private static let book: [(String, String)] = [
        ("e4 e5 Nf3 Nc6 Bc4", "Italian Game"), ("e4 e5 Nf3 Nc6 Bb5", "Ruy Lopez"), ("e4 e5 Nf3 Nc6 d4", "Scotch Game"),
        ("e4 e5 Nf3 Nf6", "Petrov Defense"), ("e4 e5 f4", "King's Gambit"), ("e4 e5 Nc3", "Vienna Game"), ("e4 e5 Nf3", "King's Knight Opening"),
        ("e4 e5", "Open Game"), ("e4 c5", "Sicilian Defense"), ("e4 e6", "French Defense"), ("e4 c6", "Caro-Kann Defense"),
        ("e4 d5", "Scandinavian Defense"), ("e4 d6", "Pirc Defense"), ("e4 g6", "Modern Defense"), ("e4 Nf6", "Alekhine Defense"),
        ("e4 Nc6", "Nimzowitsch Defense"), ("e4", "King's Pawn Opening"),
        ("d4 d5 c4 e6", "Queen's Gambit Declined"), ("d4 d5 c4 dxc4", "Queen's Gambit Accepted"), ("d4 d5 c4 c6", "Slav Defense"),
        ("d4 d5 c4", "Queen's Gambit"), ("d4 d5 Bf4", "London System"), ("d4 d5 Nf3 Nf6 Bf4", "London System"), ("d4 Nf6 Bf4", "London System"),
        ("d4 Nf6 Nf3 e6 Bf4", "London System"), ("d4 Nf6 c4 g6", "King's Indian Defense"), ("d4 Nf6 c4 e6 Nc3 Bb4", "Nimzo-Indian Defense"),
        ("d4 Nf6 c4 e6", "Indian Defense"), ("d4 f5", "Dutch Defense"), ("d4 d5", "Closed Game"), ("d4 Nf6", "Indian Defense"), ("d4", "Queen's Pawn Opening"),
        ("c4", "English Opening"), ("Nf3", "Réti Opening"), ("f4", "Bird Opening"), ("b3", "Larsen Opening")
    ]

    public static func name(for game: Game) -> String {
        guard game.start == .start else { return "Set position" }
        let line = game.moves.prefix(8).map(\.san)
        let match = book.filter { entry in
            let moves = entry.0.split(separator: " ").map(String.init)
            return line.starts(with: moves)
        }.max { $0.0.count < $1.0.count }
        return match?.1 ?? "Irregular Opening"
    }
}
