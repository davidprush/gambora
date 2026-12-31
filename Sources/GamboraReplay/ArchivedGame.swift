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
    /// Added in 1.4.0; optional so 1.0–1.3 archives decode cleanly.
    public var odds: OddsConfig?
    public var whiteProfileID: UUID?
    public var blackProfileID: UUID?
    /// Added in 1.5.0; optional so 1.0–1.4 archives decode cleanly.
    public var familyNote: String?
    public var isFavourite: Bool?
    public var isRemoteMatch: Bool?

    public var isFamilyGame: Bool {
        !isSample && ((whiteProfileID != nil && blackProfileID != nil) || isRemoteMatch == true)
    }

    public init(id: UUID = UUID(), date: Date = Date(), title: String, game: Game, white: String, black: String,
                event: String = "Casual game", analysis: GameAnalysis? = nil, isSample: Bool = false,
                odds: OddsConfig? = nil, whiteProfileID: UUID? = nil, blackProfileID: UUID? = nil,
                familyNote: String? = nil, isFavourite: Bool? = nil, isRemoteMatch: Bool? = nil) {
        self.id = id
        self.date = date
        self.title = title
        opening = Openings.name(for: game)
        result = game.outcome?.score ?? "*"
        self.analysis = analysis
        self.isSample = isSample
        self.odds = odds?.isHandicap == true ? odds : nil
        self.whiteProfileID = whiteProfileID
        self.blackProfileID = blackProfileID
        self.familyNote = familyNote
        self.isFavourite = isFavourite
        self.isRemoteMatch = isRemoteMatch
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

/// An unfinished game as it is written to disk after every move.
public struct CurrentGame: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case computer, local, lan }
    public var id: UUID
    public var kind: Kind
    public var side: Side
    public var tier: AITier
    public var startFEN: String
    public var moves: [String]
    public var whiteClock: Double?
    public var blackClock: Double?
    /// Name of the other player in a LAN match.
    public var opponentName: String?
    /// Added in 1.4.0; optional for backward compatibility.
    public var odds: OddsConfig?
    public var whiteProfileID: UUID?
    public var blackProfileID: UUID?

    public init(id: UUID, kind: Kind, side: Side, tier: AITier, game: Game, clocks: (white: Double, black: Double)?,
                opponentName: String? = nil, odds: OddsConfig? = nil, whiteProfileID: UUID? = nil, blackProfileID: UUID? = nil) {
        self.id = id
        self.kind = kind
        self.side = side
        self.tier = tier
        startFEN = game.start.fen
        moves = game.moves.map(\.move.uci)
        whiteClock = clocks?.white
        blackClock = clocks?.black
        self.opponentName = opponentName
        self.odds = odds?.isHandicap == true ? odds : nil
        self.whiteProfileID = whiteProfileID
        self.blackProfileID = blackProfileID
    }

    public var clocks: (white: Double, black: Double)? { whiteClock.flatMap { white in blackClock.map { (white, $0) } } }

    /// Rebuilds the game, or nil when the file does not hold a legal one.
    public func game() -> Game? {
        guard let start = Position(fen: startFEN) else { return nil }
        var game = Game(start: start)
        for move in moves { guard game.play(uci: move, adjudicates: false) else { return nil } }
        return game
    }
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

    // MARK: The game being played

    private var currentFile: URL { folder.appending(path: "current-game.autosave") }

    /// Keeps the running game, so it survives a restart. Nil removes the copy.
    public func keep(_ game: CurrentGame?) throws {
        if let game { try ArchiveStore.encoder.encode(game).write(to: currentFile, options: .atomic) } else if FileManager.default.fileExists(atPath: currentFile.path) {
            try FileManager.default.removeItem(at: currentFile)
        }
    }

    public func keptGame() -> CurrentGame? {
        (try? Data(contentsOf: currentFile)).flatMap { try? ArchiveStore.decoder.decode(CurrentGame.self, from: $0) }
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

    /// Updates the optional family album note for a saved game.
    public func setFamilyNote(_ note: String?, for id: UUID) throws {
        guard var entry = games.first(where: { $0.id == id }) else { return }
        let cleaned = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.familyNote = (cleaned?.isEmpty == true) ? nil : cleaned
        try save(entry)
    }

    /// Toggles the favourite star for a saved game in the family album.
    public func toggleFavourite(for id: UUID) throws {
        guard var entry = games.first(where: { $0.id == id }) else { return }
        entry.isFavourite = !(entry.isFavourite ?? false)
        try save(entry)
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
