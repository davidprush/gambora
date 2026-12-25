import CommonCrypto
import Foundation

/// The short code that names a LAN match and keys its encryption, written GMB-XXXX.
public struct MatchCode: Hashable, Sendable, CustomStringConvertible {
    public static let prefix = "GMB"
    /// No 0, O, 1, I or L, so a code can be read aloud.
    private static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")

    /// The four characters after the prefix, uppercase.
    public let suffix: String
    public var description: String { MatchCode.prefix + "-" + suffix }
    public var link: URL { URL(string: "gambora://join/" + description)! }

    public static func random() -> MatchCode {
        var generator = SystemRandomNumberGenerator()
        return MatchCode(suffix: String((0..<4).map { _ in alphabet.randomElement(using: &generator)! }))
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
        if text.hasPrefix(MatchCode.prefix), text.count > 4 {
            text = String(text.dropFirst(3))
            if text.hasPrefix("-") || text.hasPrefix(" ") { text = String(text.dropFirst()) }
        }
        guard text.count == 4, text.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else { return nil }
        suffix = text
    }

    /// 32-byte TLS pre-shared key. PBKDF2 makes guessing codes from captured traffic slow.
    public func preSharedKey() -> Data {
        let password = Array(description.utf8), salt = Array("gambora-lan-v1".utf8)
        var key = [UInt8](repeating: 0, count: 32)
        password.withUnsafeBytes { bytes in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), bytes.bindMemory(to: Int8.self).baseAddress, password.count,
                                     salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 200_000, &key, key.count)
        }
        return Data(key)
    }
}

public enum DeepLink {
    public static let scheme = "gambora"

    /// Reads gambora://join/GMB-XXXX. Anything else, including extra path parts, is refused.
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
