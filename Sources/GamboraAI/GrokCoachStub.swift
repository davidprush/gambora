import Foundation

/// Optional Grok Coach feature gate.
/// Per David's D10 approval, Grok is OFF and excluded from the release UI.
/// Local engine-driven explanations remain the sole active path.
public enum GrokCoachFeature {
    public static let isAvailable = false

    public static func isEnabled(userOptIn: Bool, available: Bool = isAvailable) -> Bool {
        available && userOptIn
    }
}
