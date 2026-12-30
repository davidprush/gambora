import Foundation
import GamboraAI
import GamboraCore

public enum PuzzleDifficulty: String, CaseIterable, Codable, Identifiable, Sendable {
    case starter, club, classic
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .starter: return "Starter"
        case .club: return "Club"
        case .classic: return "Classic"
        }
    }
}

public enum PuzzleTheme: String, CaseIterable, Codable, Identifiable, Sendable {
    case mateInOne, hangingPiece, fork, pin, backRank, skewer, classicMoment, personalMistake
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mateInOne: return "Mate in 1"
        case .hangingPiece: return "Hanging piece"
        case .fork: return "Fork"
        case .pin: return "Pin"
        case .backRank: return "Back rank"
        case .skewer: return "Skewer"
        case .classicMoment: return "Classic turning point"
        case .personalMistake: return "From your game"
        }
    }
}

/// A guided chess puzzle with validated FEN, side to move, and legal solution sequence.
public struct ChessPuzzle: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let prompt: String
    public let source: String
    public let fen: String
    /// Primary solution move(s) in UCI notation (e.g. ["b5c7"]).
    public let solutionUCI: [String]
    /// Explicitly validated equivalent first moves within 30 cp of the best.
    public let equivalentFirstUCI: [String]
    public let difficulty: PuzzleDifficulty
    public let theme: PuzzleTheme
    public let hint1: String
    public let hint2Square: String
    public let hint3Reason: String
    public let isPersonal: Bool

    public init(
        id: String,
        title: String,
        prompt: String,
        source: String,
        fen: String,
        solutionUCI: [String],
        equivalentFirstUCI: [String] = [],
        difficulty: PuzzleDifficulty,
        theme: PuzzleTheme,
        hint1: String,
        hint2Square: String,
        hint3Reason: String,
        isPersonal: Bool = false
    ) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.source = source
        self.fen = fen
        self.solutionUCI = solutionUCI
        self.equivalentFirstUCI = equivalentFirstUCI
        self.difficulty = difficulty
        self.theme = theme
        self.hint1 = hint1
        self.hint2Square = hint2Square
        self.hint3Reason = hint3Reason
        self.isPersonal = isPersonal
    }

    public var startPosition: Position? { Position(fen: fen) }

    public var solutionMoves: [Move] {
        guard var pos = startPosition else { return [] }
        var result: [Move] = []
        for uci in solutionUCI {
            guard let move = pos.move(uci: uci) else { return [] }
            result.append(move)
            pos.make(move)
        }
        return result
    }

    public enum AttemptOutcome: Equatable, Sendable {
        case solved(san: String, reason: String)
        case stepCorrect(san: String, reply: Move?)
        case incorrect(san: String)
        case illegal
    }

    /// Evaluates a player's candidate move at `stepIndex` (0-based ply in the puzzle).
    /// Accepts any immediate checkmate as solved, as well as the primary solution or validated equivalents.
    public func check(move: Move, in position: Position, stepIndex: Int = 0) -> AttemptOutcome {
        guard position.legalMoves().contains(move) else { return .illegal }
        let san = position.san(move)
        let after = position.making(move)
        // Any alternative immediate checkmate is accepted immediately.
        if after.isCheck && after.legalMoves().isEmpty {
            return .solved(san: san, reason: "\(san) delivers checkmate!")
        }
        guard stepIndex < solutionUCI.count else { return .incorrect(san: san) }
        let expected = solutionUCI[stepIndex]
        let isPrimary = move.uci == expected
        let isEquivalent = stepIndex == 0 && equivalentFirstUCI.contains(move.uci)
        guard isPrimary || isEquivalent else { return .incorrect(san: san) }

        if isEquivalent || stepIndex + 1 >= solutionUCI.count {
            return .solved(san: san, reason: hint3Reason)
        }
        let replyUCI = solutionUCI[stepIndex + 1]
        let reply = after.move(uci: replyUCI)
        return .stepCorrect(san: san, reply: reply)
    }
}

/// Built-in 24 puzzles: 6 original beginner puzzles + 1 from each of the 18 bundled Classics.
public enum BuiltInPuzzles {
    public static let starterSix: [ChessPuzzle] = [
        ChessPuzzle(
            id: "starter-01-mate-in-1",
            title: "Queen & Back-Rank Mate",
            prompt: "White to move — deliver checkmate in one move.",
            source: "Gambora Starter Set",
            fen: "6k1/5ppp/8/8/8/8/5PPP/3Q2K1 w - - 0 1",
            solutionUCI: ["d1d8"],
            difficulty: .starter,
            theme: .backRank,
            hint1: "Black's king is trapped behind its own pawns on the back rank.",
            hint2Square: "d1",
            hint3Reason: "Qd8# traps the black king on the 8th rank with no escape."
        ),
        ChessPuzzle(
            id: "starter-02-hanging-piece",
            title: "Spot the Undefended Pawn",
            prompt: "White to move — capture the undefended central pawn.",
            source: "Gambora Starter Set",
            fen: "r1bqk2r/pppp1ppp/2n2n2/2b1p3/4P3/3P1N2/PPP2PPP/RNBQKB1R w KQkq - 0 5",
            solutionUCI: ["f3e5"],
            difficulty: .starter,
            theme: .hangingPiece,
            hint1: "Check which black central pawn has no defender.",
            hint2Square: "f3",
            hint3Reason: "Nxe5 wins the central pawn and activates your knight."
        ),
        ChessPuzzle(
            id: "starter-03-knight-fork",
            title: "Royal Knight Fork",
            prompt: "White to move — attack the king and rook at the same time.",
            source: "Gambora Starter Set",
            fen: "r1b1k2r/pp3ppp/2n2q2/1N1p4/8/2P1P3/PP3PPP/R2QKB1R w KQkq - 0 10",
            solutionUCI: ["b5c7"],
            difficulty: .starter,
            theme: .fork,
            hint1: "Can your knight give check while also attacking Black's rook on a8?",
            hint2Square: "b5",
            hint3Reason: "Nxc7+ forks the king on e8 and the rook on a8."
        ),
        ChessPuzzle(
            id: "starter-04-pin",
            title: "Pin to the King",
            prompt: "White to move — pin Black's knight toward its king.",
            source: "Gambora Starter Set",
            fen: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3",
            solutionUCI: ["f1b5"],
            difficulty: .starter,
            theme: .pin,
            hint1: "Look along the diagonal from f1 toward Black's king on e8.",
            hint2Square: "f1",
            hint3Reason: "Bb5 attacks the c6 knight and lines up against the king."
        ),
        ChessPuzzle(
            id: "starter-05-mate-scholar",
            title: "Checkmate on f7",
            prompt: "White to move — find the checkmate in one.",
            source: "Gambora Starter Set",
            fen: "r1bqkbnr/pppp1ppp/2n5/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4",
            solutionUCI: ["h5f7"],
            difficulty: .starter,
            theme: .mateInOne,
            hint1: "The f7 square is only defended by Black's king, and your bishop supports it.",
            hint2Square: "h5",
            hint3Reason: "Qxf7# is checkmate — the bishop on c4 guards the queen."
        ),
        ChessPuzzle(
            id: "starter-06-skewer",
            title: "Rook Skewer",
            prompt: "White to move — drive the king off the back rank.",
            source: "Gambora Starter Set",
            fen: "4k3/8/8/8/8/8/4r3/R5K1 w - - 0 1",
            solutionUCI: ["a1a8"],
            difficulty: .club,
            theme: .skewer,
            hint1: "Check Black's king along the 8th rank.",
            hint2Square: "a1",
            hint3Reason: "Ra8+ checks the king and seizes the open 8th rank."
        )
    ]

    /// Loads all 24 built-in puzzles (6 starter + 18 from the bundled Classics).
    public static func loadAll() -> [ChessPuzzle] {
        var all = starterSix
        let classics = ClassicGames.all
        for (idx, classic) in classics.enumerated() {
            guard let game = try? classic.game() else { continue }
            let moment = classic.moments.last(where: { $0.ply >= 1 && $0.ply <= game.moves.count }) ?? classic.moments.first
            guard let m = moment, m.ply >= 1, m.ply <= game.moves.count else { continue }
            let pos = game.positions[m.ply - 1]
            let played = game.moves[m.ply - 1]
            let sideWord = pos.sideToMove == Side.white ? "White" : "Black"
            let puzzle = ChessPuzzle(
                id: String(format: "classic-%02d", idx + 1),
                title: "\(classic.name): \(m.title)",
                prompt: "\(sideWord) to move — find \(classic.players)’s key move.",
                source: "\(classic.name) (\(classic.year))",
                fen: pos.fen,
                solutionUCI: [played.move.uci],
                difficulty: .classic,
                theme: .classicMoment,
                hint1: m.note,
                hint2Square: Squares.name(played.move.from),
                hint3Reason: "\(played.san): \(m.note)"
            )
            all.append(puzzle)
        }
        return all
    }

    /// Optional daily set of 3 puzzles derived deterministically from the calendar day (no streak penalties).
    public static func dailyThree(from all: [ChessPuzzle], date: Date = Date()) -> [ChessPuzzle] {
        guard all.count >= 3 else { return all }
        let day = Calendar(identifier: .gregorian).ordinality(of: .day, in: .era, for: date) ?? 1
        let start = (day * 3) % all.count
        return [all[start % all.count], all[(start + 1) % all.count], all[(start + 2) % all.count]]
    }
}

/// Local storage for personal puzzles saved from finished games or Replay Studio.
public final class PuzzleStore {
    public let fileURL: URL
    public private(set) var personal: [ChessPuzzle] = []

    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "Gambora/personal-puzzles.json")
    }

    public init(fileURL: URL = PuzzleStore.defaultURL) {
        self.fileURL = fileURL
        reload()
    }

    public func reload() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ChessPuzzle].self, from: data) else {
            personal = []
            return
        }
        personal = decoded
    }

    public func save(_ puzzle: ChessPuzzle) throws {
        var next = personal
        if let idx = next.firstIndex(where: { $0.id == puzzle.id }) {
            next[idx] = puzzle
        } else {
            next.insert(puzzle, at: 0)
        }
        try persist(next)
    }

    public func delete(id: String) throws {
        try persist(personal.filter { $0.id != id })
    }

    /// Creates personal puzzles (up to 3) from a finished game's biggest mistakes.
    public static func fromMistakes(game: Game, analysis: GameAnalysis, title: String) -> [ChessPuzzle] {
        var candidates: [(ply: Int, drop: Int, bestUCI: String)] = []
        for ply in 1..<min(analysis.scores.count, game.moves.count + 1) {
            let before = analysis.scores[ply - 1]
            let after = analysis.scores[ply]
            let moverIsWhite = (ply % 2 == 1)
            let drop = moverIsWhite ? (before - after) : (after - before)
            if drop >= 220, let best = analysis.bestMoves?[ply - 1] {
                candidates.append((ply, drop, best))
            }
        }
        let top = candidates.sorted { $0.drop > $1.drop }.prefix(3)
        return top.compactMap { item in
            let pos = game.positions[item.ply - 1]
            guard let move = pos.move(uci: item.bestUCI) else { return nil }
            let san = pos.san(move)
            let playedSAN = game.moves[item.ply - 1].san
            let sideWord = pos.sideToMove == Side.white ? "White" : "Black"
            return ChessPuzzle(
                id: "personal-\(UUID().uuidString.prefix(8))",
                title: "Retry move \((item.ply + 1) / 2) (\(title))",
                prompt: "\(sideWord) to move — find a stronger move than \(playedSAN).",
                source: title,
                fen: pos.fen,
                solutionUCI: [move.uci],
                difficulty: .club,
                theme: .personalMistake,
                hint1: "\(playedSAN) lost about \(String(format: "%.1f", Double(item.drop) / 100.0)) pawns. Look for a safer or sharper alternative.",
                hint2Square: Squares.name(move.from),
                hint3Reason: "\(san) kept the position much stronger than \(playedSAN).",
                isPersonal: true
            )
        }
    }

    private func persist(_ items: [ChessPuzzle]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(items)
        try data.write(to: fileURL, options: .atomic)
        personal = items
    }
}
