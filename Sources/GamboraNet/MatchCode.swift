import CommonCrypto
import CryptoKit
import Foundation

/// The short code that names a LAN match and keys its encryption, written GMB-XXXXXX.
public struct MatchCode: Hashable, Sendable, CustomStringConvertible {
    public static let prefix = "GMB"
    /// No 0, O, 1, I or L, so a code can be read aloud.
    private static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")

    /// Characters after the prefix. Six of 31 letters and digits give about 890 million codes.
    public static let length = 6

    /// The characters after the prefix, uppercase.
    public let suffix: String
    public var description: String { MatchCode.prefix + "-" + suffix }
    public var link: URL { URL(string: "gambora://join/" + description)! }

    public static func random() -> MatchCode {
        var generator = SystemRandomNumberGenerator()
        return MatchCode(suffix: String((0..<length).map { _ in alphabet.randomElement(using: &generator)! }))
    }

    private init(suffix: String) { self.suffix = suffix }

    /// Accepts a code, a bare suffix, or an invite link, in any letter case and with surrounding text trimmed.
    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("gambora:") {
            guard let url = URL(string: text), let code = DeepLink.parse(url) else { return nil }
            self = code
            return
        }
        text = text.uppercased()
        // A bare suffix may itself start with the letters GMB.
        if text.hasPrefix(MatchCode.prefix), text.count > MatchCode.length {
            text = String(text.dropFirst(3))
            if text.hasPrefix("-") || text.hasPrefix(" ") { text = String(text.dropFirst()) }
        }
        guard text.count == MatchCode.length, text.allSatisfy(MatchCode.alphabet.contains) else { return nil }
        suffix = text
    }

    /// PBKDF2 rounds. They make guessing codes from captured traffic slow.
    static let rounds: UInt32 = 600_000

    /// 32-byte TLS pre-shared key. The salt is new for every match, so no table of keys can be prepared in advance.
    public func preSharedKey(salt: MatchSalt) -> Data {
        let password = Array(description.utf8), salt = Array("gambora-lan-v2".utf8) + Array(salt.data)
        var key = [UInt8](repeating: 0, count: 32)
        password.withUnsafeBytes { bytes in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), bytes.bindMemory(to: Int8.self).baseAddress, password.count,
                                     salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), MatchCode.rounds, &key, key.count)
        }
        return Data(key)
    }
}

/// Random bytes mixed into the key of one match. They are not secret and travel in the Bonjour record.
public struct MatchSalt: Hashable, Sendable {
    public static let length = 16
    public let data: Data

    public static func random() -> MatchSalt {
        var generator = SystemRandomNumberGenerator()
        return MatchSalt(data: Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    private init(data: Data) { self.data = data }

    /// Reads the hexadecimal form from a Bonjour record.
    public init?(_ hex: String) {
        guard hex.utf8.count == MatchSalt.length * 2 else { return nil }
        var bytes = Data(), rest = Substring(hex)
        while !rest.isEmpty {
            guard rest.first != "+", rest.first != "-", let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        data = bytes
    }

    public var hex: String { data.map { String(format: "%02x", $0) }.joined() }

    /// Deterministic per-match salt for direct address+code joins when no Bonjour TXT record is present.
    public static func direct(for code: MatchCode) -> MatchSalt {
        let digest = SHA256.hash(data: Data(("gambora-direct-v1:" + code.description).utf8))
        return MatchSalt(data: Data(digest.prefix(length)))
    }
}

public enum DeepLink {
    public static let scheme = "gambora"

    /// Reads gambora://join/GMB-XXXXXX. Anything else, including extra path parts, is refused.
    public static func parse(_ url: URL) -> MatchCode? {
        guard url.scheme?.lowercased() == scheme, url.host()?.lowercased() == "join" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 1, parts[0].uppercased().hasPrefix(MatchCode.prefix + "-") else { return nil }
        return MatchCode(parts[0])
    }

    public static func inviteText(_ code: MatchCode) -> String {
        "Join my Gambora match\n\(code.link.absoluteString)\nCode \(code)"
    }
}
