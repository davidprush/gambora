import Foundation
import GamboraAI
import GamboraCore
import GamboraReplay

/// Plays the bundled demonstration games with the app's own engine, so every move is original and every player is fictional.
enum SampleMaker {
    struct Plan {
        let id: String, date: String, white: String, black: String, event: String, line: String, result: String
        let whiteSpread: Int, blackSpread: Int
    }

    static let plans = [
        Plan(id: "5A1E0001-0000-4000-8000-000000000001", date: "2026-12-21", white: "Rowan Vale", black: "Mira Oduya", event: "Lantern Cup (demo)",
             line: "e4 e5 Nf3 Nc6 Bc4 Bc5 c3 Nf6 d3 d6", result: "1-0", whiteSpread: 6, blackSpread: 75),
        Plan(id: "5A1E0001-0000-4000-8000-000000000002", date: "2026-12-19", white: "Ines Halloran", black: "Teo Marchetti", event: "Harbour Open (demo)",
             line: "d4 d5 c4 e6 Nc3 Nf6 Bg5 Be7", result: "1/2-1/2", whiteSpread: 10, blackSpread: 10),
        Plan(id: "5A1E0001-0000-4000-8000-000000000003", date: "2026-12-18", white: "Kaito Brandt", black: "Selma Quill", event: "Night Rapid (demo)",
             line: "e4 c5 Nf3 d6 d4 cxd4 Nxd4 Nf6 Nc3 a6", result: "0-1", whiteSpread: 75, blackSpread: 6),
        Plan(id: "5A1E0001-0000-4000-8000-000000000004", date: "2026-12-15", white: "Odette Farrow", black: "Bram Castellan", event: "Lantern Cup (demo)",
             line: "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7", result: "1-0", whiteSpread: 6, blackSpread: 75),
        Plan(id: "5A1E0001-0000-4000-8000-000000000005", date: "2026-12-12", white: "Juno Aldermoor", black: "Pax Lindqvist", event: "Harbour Open (demo)",
             line: "e4 e6 d4 d5 Nc3 Nf6 e5 Nfd7", result: "1-0", whiteSpread: 6, blackSpread: 80),
        Plan(id: "5A1E0001-0000-4000-8000-000000000006", date: "2026-12-09", white: "Wren Castile", black: "Ilse Varga", event: "Night Rapid (demo)",
             line: "d4 d5 Bf4 Nf6 e3 c5 c3 Nc6", result: "0-1", whiteSpread: 80, blackSpread: 6)
    ]

    static func play(_ plan: Plan, seed: UInt64, searcher: Searcher) -> Game {
        var game = Game()
        for san in plan.line.split(separator: " ") { precondition(game.play(san: String(san))) }
        while !game.isOver, game.moves.count < 130 {
            var settings = SearchSettings()
            settings.depth = 12
            settings.nodeLimit = 60_000
            settings.seed = seed
            settings.spread = game.position.sideToMove == .white ? plan.whiteSpread : plan.blackSpread
            guard let result = searcher.search(game.position, history: game.history, settings: settings) else { break }
            game.play(result.move)
        }
        return game
    }

    static func run(_ file: URL) throws {
        let searcher = Searcher(tableBits: 16)
        var entries = [String]()
        for plan in plans {
            var chosen: (Game, GameAnalysis)?
            for seed in 1...60 {
                let game = play(plan, seed: UInt64(seed), searcher: searcher)
                guard game.outcome?.score == plan.result, (40...118).contains(game.moves.count), let analysis = GameAnalysis.run(game, nodes: 60_000) else { continue }
                // Prefer a game with something to look at on the timeline.
                let kinds = Set(analysis.marks.values)
                if chosen == nil || kinds.count > Set(chosen!.1.marks.values).count { chosen = (game, analysis) }
                if kinds.count >= 3 || (plan.result == "1/2-1/2" && kinds.count >= 1) { break }
            }
            guard let (game, analysis) = chosen else { fatalError("no game for \(plan.white)") }
            print(plan.white, plan.black, game.moves.count, game.outcome!, analysis.marks.values.map(\.rawValue).sorted())
            let moves = game.moves.map(\.san).joined(separator: " ")
            let marks = analysis.marks.sorted { $0.key < $1.key }.map { "\($0.key): .\($0.value.rawValue)" }.joined(separator: ", ")
            entries.append("""
                    sample("\(plan.id)", "\(plan.date)", "\(plan.white)", "\(plan.black)", "\(plan.event)",
                           "\(moves)",
                           [\(analysis.scores.map(String.init).joined(separator: ", "))],
                           [\(marks.isEmpty ? ":" : marks)])
            """)
        }
        let text = """
        import Foundation
        import GamboraAI
        import GamboraCore

        /// Demonstration games played by the app's own engine. All players and events are fictional.
        /// Written by: GamboraRenderTool samples Sources/GamboraReplay/SampleGames.swift
        public enum SampleGames {
            public static let all: [ArchivedGame] = [
        \(entries.joined(separator: ",\n"))
            ]

            private static func sample(_ id: String, _ day: String, _ white: String, _ black: String, _ event: String,
                                       _ moves: String, _ scores: [Int], _ marks: [Int: MoveMark]) -> ArchivedGame {
                var game = Game()
                for san in moves.split(separator: " ") { game.play(san: String(san)) }
                let date = (try? Date(day + "T12:00:00Z", strategy: .iso8601)) ?? Date(timeIntervalSince1970: 0)
                return ArchivedGame(id: UUID(uuidString: id) ?? UUID(), date: date, title: white + " – " + black, game: game, white: white, black: black,
                                    event: event, analysis: GameAnalysis(scores: scores, marks: marks), isSample: true)
            }
        }

        """
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
}
