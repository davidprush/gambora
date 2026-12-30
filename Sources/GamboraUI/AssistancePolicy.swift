import Foundation
import GamboraNet

/// Central fair-play policy for all assistance, learning, and analysis features (U3/D8).
public struct AssistancePolicy: Equatable, Sendable {
    public let isActiveLAN: Bool
    public let allowsHints: Bool
    public let allowsEvaluation: Bool
    public let allowsTakebacks: Bool

    public init(isActiveLAN: Bool, rules: MatchRules?) {
        self.isActiveLAN = isActiveLAN
        if isActiveLAN, let rules {
            allowsHints = rules.hints
            allowsEvaluation = rules.liveEval
            allowsTakebacks = rules.allowTakebacks
        } else {
            allowsHints = true
            allowsEvaluation = true
            allowsTakebacks = true
        }
    }

    /// Coach explanations, blunder warnings, threat arrows, and board annotations require Hints.
    public var allowsCoach: Bool { allowsHints }
    /// Move-quality centipawn values and evaluation graphs require Live Evaluation.
    public var allowsCoachScores: Bool { allowsEvaluation }
    /// Coach "Try another move" / blunder hold counts as a takeback when a LAN match is active.
    public var allowsCoachRetry: Bool { allowsHints && allowsTakebacks }
    /// Learn tab (puzzles & progress) stays closed during any active LAN match.
    public var allowsLearnTab: Bool { !isActiveLAN }
    /// Alternate replay or imported position analysis is blocked during any active LAN match.
    public var allowsAlternateAnalysis: Bool { !isActiveLAN }
}
