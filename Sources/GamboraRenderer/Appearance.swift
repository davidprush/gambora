import Foundation
import simd

public enum PieceSet: String, CaseIterable, Codable, Sendable, Identifiable {
    case staunton, brass, crystal, wood, explorer
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .staunton: return "Staunton Modern"
        case .brass: return "Architectural Brass"
        case .crystal: return "Crystal"
        case .wood: return "Classic Wood"
        case .explorer: return "Explorer"
        }
    }

    public var detail: String {
        switch self {
        case .staunton: return "Ivory with warm gold, obsidian with brass"
        case .brass: return "Brass fittings on both sides"
        case .crystal: return "Clear and smoked crystal"
        case .wood: return "Boxwood and rosewood"
        case .explorer: return "Amber and jade enamel with gold trim"
        }
    }

    /// Body and accent material numbers used by the shader.
    func materials(white: Bool) -> (body: Float, accent: Float) {
        switch self {
        case .staunton: return white ? (0, 8) : (1, 2)
        case .brass: return white ? (0, 2) : (2, 1)
        case .crystal: return white ? (3, 3) : (4, 4)
        case .wood: return white ? (5, 5) : (6, 6)
        case .explorer: return white ? (9, 8) : (10, 2)
        }
    }
}

public enum BoardStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case walnut, slate, maple, foreststone
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .walnut: return "Walnut"
        case .slate: return "Slate"
        case .maple: return "Maple"
        case .foreststone: return "Foreststone"
        }
    }

    public var detail: String {
        switch self {
        case .walnut: return "Walnut and slate"
        case .slate: return "Midnight obsidian and grey stone"
        case .maple: return "Maple and walnut"
        case .foreststone: return "Cream stone and deep forest green"
        }
    }

    var index: Float { Float(BoardStyle.allCases.firstIndex(of: self)!) }
}

public enum ShadowQuality: String, CaseIterable, Codable, Sendable, Identifiable {
    case low, medium, high
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    var mapSize: Int { [1024, 2048, 4096][ShadowQuality.allCases.firstIndex(of: self)!] }
    var taps: Float { [8, 14, 22][ShadowQuality.allCases.firstIndex(of: self)!] }
}

/// Everything about the look that is not part of the game.
public struct RenderStyle: Equatable, Sendable {
    public var pieces = PieceSet.staunton
    public var board = BoardStyle.walnut
    public var shadows = ShadowQuality.high
    public var showsCoordinates = true
    public var reflections = true
    /// 0...1 strength of the highlight glow.
    public var glow: Float = 1
    public var isLight = false
    /// Subtle capture glint and check pulse (off under Reduce Motion).
    public var moveEffects = true
    /// Optional phase-based lighting shift (off by default).
    public var phaseLighting = false
    public init() {}

    var backdropInner: Vec4 { isLight ? Vec4(0.80, 0.84, 0.90, 1) : Vec4(0.018, 0.034, 0.075, 0) }
    var backdropOuter: Vec4 { isLight ? Vec4(0.56, 0.62, 0.71, 1) : Vec4(0.0028, 0.0048, 0.0115, 0) }

    /// Selected, move, capture, last move, check and hint colours in linear light.
    var accents: [Vec4] {
        [Vec4(0.16, 0.92, 0.86, 1), Vec4(0.10, 0.66, 1.00, 1), Vec4(1.00, 0.13, 0.09, 1), Vec4(0.80, 0.56, 0.12, 1),
         Vec4(1.00, 0.05, 0.03, 1), Vec4(1.00, 0.63, 0.12, 1)]
    }
}
