import AppKit
import SwiftUI

/// Settings, Appearance. System is the default and follows macOS.
public enum ThemeMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// Nil lets macOS decide.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Optional accent hue in Settings -> Appearance. Blue is the 1.3.0 default; Gold changes only the accent hue.
public enum AccentChoice: String, CaseIterable, Codable, Identifiable, Sendable {
    case blue, gold
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public var subtitle: String { self == .blue ? "1.3.0 default" : "Optional warm hue" }
}

public struct Palette: Sendable {
    public let isDark: Bool
    public let accentChoice: AccentChoice
    public let window: Color
    public let card: Color
    public let inset: Color
    public let raised: Color
    public let border: Color
    public let text: Color
    public let secondary: Color
    public let muted: Color
    public let accent: Color
    public let accentSoft: Color
    public let onAccent: Color
    public let gold: Color
    public let cyan: Color
    public let green: Color
    public let red: Color
    public let purple: Color

    /// Exact 1.3.0 dark palette (Blue default).
    public static let dark = Palette.make(isDark: true, accent: .blue)
    /// Exact 1.3.0 light palette (Blue default).
    public static let light = Palette.make(isDark: false, accent: .blue)

    public static func make(isDark: Bool, accent choice: AccentChoice) -> Palette {
        if isDark {
            let accent = choice == .blue ? Color(hex: 0x1F7AF0) : Color(hex: 0xE2B34B)
            let accentSoft = choice == .blue ? Color(hex: 0x17335F) : Color(hex: 0x3D3115)
            let onAccent = choice == .blue ? Color.white : Color(hex: 0x181204)
            return Palette(
                isDark: true, accentChoice: choice,
                window: Color(hex: 0x0A0F1A), card: Color(hex: 0x101828), inset: Color(hex: 0x0B111D), raised: Color(hex: 0x1D2738),
                border: Color(hex: 0x2A3851), text: Color(hex: 0xF2F6FC), secondary: Color(hex: 0xBAC6D8), muted: Color(hex: 0x8D9BB1),
                accent: accent, accentSoft: accentSoft, onAccent: onAccent,
                gold: Color(hex: 0xF3C766), cyan: Color(hex: 0x57CFFF),
                green: Color(hex: 0x46D98A), red: Color(hex: 0xFF7A7A), purple: Color(hex: 0xB99AFF)
            )
        } else {
            let accent = choice == .blue ? Color(hex: 0x1668DC) : Color(hex: 0x9A6700)
            let accentSoft = choice == .blue ? Color(hex: 0xDCE9FD) : Color(hex: 0xF7E8C3)
            let onAccent = Color.white
            return Palette(
                isDark: false, accentChoice: choice,
                window: Color(hex: 0xEEF1F6), card: Color(hex: 0xFFFFFF), inset: Color(hex: 0xF4F6FA), raised: Color(hex: 0xE6EAF1),
                border: Color(hex: 0xCDD5E1), text: Color(hex: 0x121A29), secondary: Color(hex: 0x3C4A60), muted: Color(hex: 0x5D6A80),
                accent: accent, accentSoft: accentSoft, onAccent: onAccent,
                gold: Color(hex: 0x8A5A00), cyan: Color(hex: 0x006C9E),
                green: Color(hex: 0x14753F), red: Color(hex: 0xBE2A2A), purple: Color(hex: 0x6B44C4)
            )
        }
    }

    /// sRGB hex values for contrast verification in tests.
    public static func contrastRatio(fgHex: UInt32, bgHex: UInt32) -> Double {
        func lum(_ hex: UInt32) -> Double {
            func ch(_ shift: UInt32) -> Double {
                let s = Double((hex >> shift) & 0xFF) / 255.0
                return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * ch(16) + 0.7152 * ch(8) + 0.0722 * ch(0)
        }
        let l1 = lum(fgHex), l2 = lum(bgHex)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}

extension Palette {
    /// The palette on glass. Quiet text is a little stronger there, because the board shows through.
    var onGlass: Palette {
        Palette(isDark: isDark, accentChoice: accentChoice, window: window, card: card, inset: inset, raised: raised, border: border, text: text, secondary: secondary, muted: secondary,
                accent: accent, accentSoft: accentSoft, onAccent: onAccent, gold: gold, cyan: cyan, green: green, red: red, purple: purple)
    }

    /// Text that acts as a button.
    var link: Color {
        if accentChoice == .gold {
            return isDark ? Color(hex: 0xF3C766) : Color(hex: 0x855700)
        }
        return isDark ? Color(hex: 0x8FC0FF) : Color(hex: 0x0F55BB)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.dark }
private struct StillBoardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }

    /// Draws the board as one still image instead of a live Metal view. Used for window pictures in tests and documentation.
    public var stillBoard: Bool {
        get { self[StillBoardKey.self] }
        set { self[StillBoardKey.self] = newValue }
    }
}

/// Applies the chosen theme and accent, handing the matching palette to everything inside.
struct Themed<Content: View>: View {
    let mode: ThemeMode
    var accent: AccentChoice = .blue
    @ViewBuilder var content: Content

    var body: some View { Resolved(accent: accent, content: content).preferredColorScheme(mode.colorScheme) }

    private struct Resolved: View {
        let accent: AccentChoice
        let content: Content
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let palette = Palette.make(isDark: scheme == .dark, accent: accent)
            content
                .environment(\.palette, palette)
                .foregroundStyle(palette.text)
                .tint(palette.accent)
                .background(palette.window.ignoresSafeArea())
        }
    }
}
