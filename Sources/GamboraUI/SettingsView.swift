import GamboraCore
import GamboraRenderer
import SwiftUI

public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case appearance, pieces, board, camera, audio, highlights, hud
    public var id: String { rawValue }
    var title: String { self == .hud ? "HUD" : rawValue.capitalized }
    var icon: String {
        switch self {
        case .appearance: return "circle.lefthalf.filled"
        case .pieces: return "crown"
        case .board: return "square.grid.2x2"
        case .camera: return "video"
        case .audio: return "speaker.wave.2"
        case .highlights: return "sparkles"
        case .hud: return "rectangle.on.rectangle"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    public init(model: AppModel) {
        self.model = model
        settings = model.settings
    }

    public var body: some View {
        Themed(mode: settings.values.theme, accent: settings.values.accent) { SettingsContent(model: model, settings: settings) }
            .frame(width: 720, height: 540)
    }
}

private struct SettingsContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject private var store = RendererStore.shared
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                ForEach(SettingsSection.allCases) { section in
                    let chosen = model.settingsSection == section
                    Button { model.settingsSection = section } label: {
                        HStack(spacing: 8) {
                            Image(systemName: section.icon).frame(width: 20)
                            Text(section.title)
                        }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(chosen ? palette.onAccent : palette.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(chosen ? palette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12)
            .frame(width: 166)
            .background(palette.card)
            Divider().overlay(palette.border)
            VStack(alignment: .leading, spacing: 18) {
                Text(model.settingsSection.title).font(.system(size: 20, weight: .bold))
                page
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onAppear { store.load() }
    }

    @ViewBuilder private var page: some View {
        switch model.settingsSection {
        case .appearance: appearance
        case .pieces: pieces
        case .board: board
        case .camera: camera
        case .audio: AudioSettings(sound: model.sound, settings: settings)
        case .highlights: highlights
        case .hud: HUDSettingsPage(hud: model.hud)
        }
    }

    private func line<Control: View>(_ title: String, _ detail: String? = nil, @ViewBuilder _ control: () -> Control) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(palette.muted) }
            }
            Spacer(minLength: 16)
            control()
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        line(title) {
            HStack(spacing: 12) {
                Track(value: value, range: 0...1, label: title).frame(width: 230)
                Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(palette.secondary).frame(width: 40, alignment: .trailing)
            }
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 18) {
            line("Theme", settings.values.theme == .system ? "Follows macOS" : nil) {
                Choices(values: ThemeMode.allCases.map { ($0, $0.title) }, selection: $settings.values.theme, label: "Theme")
            }
            line("Accent", "Blue is default; Gold changes only the accent hue") {
                Choices(values: AccentChoice.allCases.map { ($0, $0.title) }, selection: $settings.values.accent, label: "Accent")
            }
            line("Piece set") { Choices(values: PieceSet.allCases.map { ($0, short($0)) }, selection: $settings.values.pieces, label: "Piece set") }
            line("Board material") { Choices(values: BoardStyle.allCases.map { ($0, $0.title) }, selection: $settings.values.board, label: "Board material") }
            line("Shadow quality") { Choices(values: ShadowQuality.allCases.map { ($0, $0.title) }, selection: $settings.values.shadows, label: "Shadow quality") }
            Divider().overlay(palette.border)
            Toggle("Game panel", isOn: $settings.values.showsHUD).toggleStyle(SwitchStyle())
            Toggle("Evaluation bar", isOn: $settings.values.showsEvaluation).toggleStyle(SwitchStyle())
            Toggle("Move list", isOn: $settings.values.showsMoves).toggleStyle(SwitchStyle())
            Toggle("Voice-free emotes in remote matches", isOn: $settings.values.showEmotes).toggleStyle(SwitchStyle())
            Toggle("Extended remote reconnect (180 s)", isOn: $settings.values.remoteReconnectExtended).toggleStyle(SwitchStyle())
                .onChange(of: settings.values.remoteReconnectExtended) { _, extended in
                    model.lan.remoteReconnectWindow = extended ? 180.0 : 90.0
                }
            Toggle("Kid-friendly mode (\(model.activeProfile.nickname))", isOn: Binding(
                get: { model.activeProfile.isKidFriendly },
                set: { model.profiles.setKidFriendly($0, for: model.activeProfile.id); model.objectWillChange.send() }
            )).toggleStyle(SwitchStyle())
        }
    }

    private func short(_ set: PieceSet) -> String {
        switch set {
        case .staunton: return "Staunton"
        case .brass: return "Brass"
        case .crystal: return "Crystal"
        case .wood: return "Wood"
        case .explorer: return "Explorer"
        }
    }

    private var pieces: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            ForEach(PieceSet.allCases) { set in
                option(set.title, set.detail, settings.values.pieces == set) { settings.values.pieces = set } picture: {
                    HStack(spacing: -22) {
                        PieceTile(piece: Piece(.white, .king), set: set, size: 92)
                        PieceTile(piece: Piece(.white, .knight), set: set, size: 92)
                        PieceTile(piece: Piece(.black, .queen), set: set, size: 92)
                    }
                    .frame(maxWidth: .infinity).frame(height: 108)
                    .background(LinearGradient(colors: [Color(hex: 0x7F8EA6), Color(hex: 0x4A566B)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var board: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                ForEach(BoardStyle.allCases) { style in
                    option(style.title, style.detail, settings.values.board == style) { settings.values.board = style } picture: { BoardSwatch(style: style).frame(height: 104) }
                }
            }
            Toggle("Coordinates", isOn: $settings.values.coordinates).toggleStyle(SwitchStyle())
            Toggle("Reflections", isOn: $settings.values.reflections).toggleStyle(SwitchStyle())
            line("Shadow quality") { Choices(values: ShadowQuality.allCases.map { ($0, $0.title) }, selection: $settings.values.shadows, label: "Shadow quality") }
        }
    }

    private func option<Picture: View>(_ title: String, _ detail: String, _ chosen: Bool, _ action: @escaping () -> Void, @ViewBuilder picture: () -> Picture) -> some View {
        let picture = picture()
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                picture.clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(palette.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chosen ? palette.accentSoft : palette.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? palette.accent : palette.border, lineWidth: chosen ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var camera: some View {
        VStack(alignment: .leading, spacing: 18) {
            Toggle("120 Hz ProMotion", isOn: $settings.values.proMotion).toggleStyle(SwitchStyle())
            Text("Runs at up to 120 frames per second on displays that support it, and 60 on others.").font(.system(size: 12)).foregroundStyle(palette.muted)
            slider("Orbit inertia", $settings.values.orbitInertia)
            slider("Zoom inertia", $settings.values.zoomInertia)
            Toggle("Turn the board when you play Black", isOn: $settings.values.flipsForBlack).toggleStyle(SwitchStyle())
            Divider().overlay(palette.border)
            line("View now", "Keys 1 to 5 in the main window") {
                Choices(values: CameraPreset.allCases.map { ($0, ["White", "Black", "Overhead", "Cinematic", "Free"][$0.rawValue - 1]) },
                        selection: Binding(get: { model.board.preset }, set: { model.board.select($0); model.objectWillChange.send() }), label: "Camera view")
            }
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 18) {
            Toggle("Legal move dots and capture rings", isOn: $settings.values.legalMoves).toggleStyle(SwitchStyle())
            Toggle("Last move", isOn: $settings.values.lastMove).toggleStyle(SwitchStyle())
            Toggle("Glow under a king in check", isOn: $settings.values.checkGlow).toggleStyle(SwitchStyle())
            slider("Glow strength", $settings.values.glow)
        }
    }
}

/// Close picture of a board material.
private struct BoardSwatch: View {
    let style: BoardStyle
    @ObservedObject private var store = RendererStore.shared
    @State private var image: CGImage?
    @Environment(\.stillBoard) private var still

    var body: some View {
        GeometryReader { geometry in
            if let picture = image ?? (still ? draw(geometry.size) : nil) {
                Image(decorative: picture, scale: 2).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
            } else {
                Color.gray.opacity(0.2).onAppear { image = draw(geometry.size) }.onChange(of: store.renderer == nil) { image = draw(geometry.size) }
            }
        }
    }

    private func draw(_ size: CGSize) -> CGImage? {
        guard let renderer = store.renderer, size.width > 2 else { return nil }
        var look = RenderStyle()
        look.board = style
        return try? renderer.image(BoardScene(.start), camera: OrbitCamera(preset: .free), style: look, width: Int(size.width * 2), height: Int(size.height * 2))
    }
}
