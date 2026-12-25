import Foundation

public struct PGNGame: Sendable {
    public var tags: [(name: String, value: String)]
    public var game: Game
    /// The result token written in the file: 1-0, 0-1, 1/2-1/2 or *.
    public var result: String

    public func tag(_ name: String) -> String? { tags.first { $0.name == name }?.value }
}

public enum PGNError: Error, Equatable, LocalizedError {
    case badStart(String)
    case illegalMove(String, ply: Int)
    case unterminated
    case empty

    public var errorDescription: String? {
        switch self {
        case .badStart(let fen): return "The FEN tag is not a valid position: \(fen)"
        case .illegalMove(let text, let ply): return "Move \(ply / 2 + 1) (\(text)) is not legal in this game."
        case .unterminated: return "A comment or variation is not closed."
        case .empty: return "There are no moves or tags in this text."
        }
    }
}

public enum PGN {
    /// Reads the first game: tags, movetext, comments, NAGs and nested variations. Variations are skipped.
    public static func parse(_ text: String) throws -> PGNGame {
        var tags = [(name: String, value: String)]()
        var tokens = [String]()
        let chars = Array(text)
        var i = 0
        var depth = 0
        var word = ""
        func flush() {
            if !word.isEmpty, depth == 0 { tokens.append(word) }
            word = ""
        }
        scan: while i < chars.count {
            let c = chars[i]
            switch c {
            case "[" where depth == 0 && word.isEmpty:
                if !tokens.isEmpty { break scan }
                var name = "", value = ""
                i += 1
                while i < chars.count, chars[i] != "\"", chars[i] != "]" {
                    if !chars[i].isWhitespace { name.append(chars[i]) }
                    i += 1
                }
                if i < chars.count, chars[i] == "\"" {
                    i += 1
                    while i < chars.count, chars[i] != "\"" {
                        if chars[i] == "\\", i + 1 < chars.count { i += 1 }
                        value.append(chars[i])
                        i += 1
                    }
                    while i < chars.count, chars[i] != "]" { i += 1 }
                }
                if i >= chars.count { throw PGNError.unterminated }
                tags.append((name, value))
            case "{":
                flush()
                while i < chars.count, chars[i] != "}" { i += 1 }
                if i >= chars.count { throw PGNError.unterminated }
            case ";":
                flush()
                while i < chars.count, !chars[i].isNewline { i += 1 }
            case "(":
                flush()
                depth += 1
            case ")":
                flush()
                depth -= 1
                if depth < 0 { throw PGNError.unterminated }
            case ".":
                // Everything before a dot is a move number.
                word = ""
            default:
                if c.isWhitespace { flush() } else { word.append(c) }
            }
            i += 1
        }
        flush()
        if depth != 0 { throw PGNError.unterminated }

        var start = Position.start
        if let fen = tags.first(where: { $0.name == "FEN" })?.value {
            guard let parsed = Position(fen: fen) else { throw PGNError.badStart(fen) }
            start = parsed
        }
        var game = Game(start: start)
        var result = "*"
        for token in tokens {
            if ["1-0", "0-1", "1/2-1/2", "*"].contains(token) {
                result = token
                break
            }
            if token.hasPrefix("$") || token.allSatisfy({ $0.isNumber }) || token.allSatisfy({ "!?".contains($0) }) { continue }
            guard game.play(san: token) else { throw PGNError.illegalMove(token, ply: game.moves.count) }
        }
        if tags.isEmpty, game.moves.isEmpty { throw PGNError.empty }
        if game.outcome == nil, result != "*" {
            switch result {
            case "1-0": game.finish(.resignation, loser: .black)
            case "0-1": game.finish(.resignation, loser: .white)
            default: game.finish(.agreement)
            }
        }
        return PGNGame(tags: tags, game: game, result: result)
    }

    public static func export(_ game: Game, tags extra: [(name: String, value: String)] = []) -> String {
        let result = game.outcome?.score ?? "*"
        var tags: [(name: String, value: String)] = [
            ("Event", "Casual game"), ("Site", "Gambora"), ("Date", "????.??.??"), ("Round", "-"),
            ("White", "White"), ("Black", "Black"), ("Result", result)
        ]
        for tag in extra where tag.name != "Result" {
            if let index = tags.firstIndex(where: { $0.name == tag.name }) { tags[index].value = tag.value } else { tags.append(tag) }
        }
        if game.start != .start {
            tags.append(("SetUp", "1"))
            tags.append(("FEN", game.start.fen))
        }
        var out = tags.map { tag in
            let value = tag.value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "[\(tag.name) \"\(value)\"]"
        }.joined(separator: "\n") + "\n\n"

        var words = [String]()
        for (index, played) in game.moves.enumerated() {
            let position = game.positions[index]
            if position.sideToMove == .white {
                words.append("\(position.fullmoveNumber).")
            } else if index == 0 {
                words.append("\(position.fullmoveNumber)...")
            }
            words.append(played.san)
        }
        words.append(result)
        var line = ""
        for word in words {
            if line.count + word.count + 1 > 80 {
                out += line + "\n"
                line = ""
            }
            line += line.isEmpty ? word : " " + word
        }
        return out + line + "\n"
    }
}
