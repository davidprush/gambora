import AppKit
import GamboraAI
import GamboraCore
import GamboraRenderer
import GamboraReplay
import SwiftUI

/// The 1.5.1 menu bar: Gambora | File | Edit | View | Game | Window | Help.
/// Every build 17 command keeps its shortcut (see `GamboraMenuSpec.legacyCommands`).
public struct GamboraCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var board: BoardController
    @ObservedObject var replay: ReplayModel
    @ObservedObject var hud: HUDPanelManager

    public init(model: AppModel) {
        self.model = model
        settings = model.settings
        board = model.board
        replay = model.replay
        hud = model.hud
    }

    /// The board the camera menu acts on.
    private var shown: BoardController { model.tab == .replay ? model.replay.board : model.board }

    public var body: some Commands {
        // File: replaces SwiftUI's New item, so there is no "New Window".
        CommandGroup(replacing: .newItem) {
            Button("New Game…") { model.showsNewGame = true }.menuShortcut(GamboraMenuSpec.newGame)
            Divider()
            Button("Open Replay Studio") { model.tab = .replay }.menuShortcut(GamboraMenuSpec.openReplay)
            Button("Classics") { model.tab = .replay; replay.show(.classics) }.disabled(replay.classics.isEmpty)
            Button("My Games") { model.tab = .replay; replay.show(.mine) }
            Divider()
            Button("Import PGN…") { model.tab = .replay; replay.importPGN() }.menuShortcut(GamboraMenuSpec.importPGN)
            Button("Export PGN…") { if let game = replay.current { replay.export(game) } }.menuShortcut(GamboraMenuSpec.exportPGN)
                .disabled(replay.current == nil)
            Button("Copy Game (PGN)") { copy(PGN.export(model.game)) }.disabled(model.game.moves.isEmpty)
            Button("Copy Classic to My Games") { replay.copyToMyGames() }.disabled(replay.classic == nil || model.tab != .replay)
        }
        // Edit: replaces Undo/Redo, which the game never used.
        CommandGroup(replacing: .undoRedo) {
            Button(model.isUndoLocked ? "Undo Move (Locked by Match Rules)" : "Undo Move") { model.tab = .play; model.undo() }
                .menuShortcut(GamboraMenuSpec.undoMove).disabled(!model.canUndo)
            Button("Enter Move…") { model.beginMoveEntry() }.menuShortcut(GamboraMenuSpec.enterMove).disabled(!model.isPlayersTurn)
            Divider()
            Button("Copy Position (FEN)") { copy(model.game.position.fen) }
        }
        // Help keeps SwiftUI's standard Gambora Help item (⌘?).
        // Gambora: the standard Settings… (⌘,) opens the Settings window; the old Settings sections follow it.
        CommandGroup(before: .appSettings) {
            Menu("Settings Sections") { SettingsMenuItems(model: model) }
        }
        CommandGroup(before: .toolbar) {
            viewItems
        }
        CommandMenu("Game") {
            Button(model.isHintLocked ? "Hint (Locked by Match Rules)" : model.hint == nil ? "Hint" : "Hide Hint") { model.tab = .play; model.requestHint() }
                .menuShortcut(GamboraMenuSpec.hint).disabled(!model.canHint)
            Divider()
            if model.opponent == .lan { Button("Offer Draw") { model.offerDraw() }.disabled(model.game.isOver) }
            Button("Resign…") { model.requestResign() }.disabled(model.game.isOver || model.game.moves.isEmpty)
            Divider()
            Menu("AI") { aiItems }
            Menu("Multiplayer") { multiplayerItems }
            Menu("Replay") { replayPlaybackItems }
        }
    }

    @ViewBuilder private var viewItems: some View {
        // Without a modifier the key would be taken from a text field, so it is off while something is typed.
        Toggle("Fullscreen Board", isOn: Binding(get: { hud.isOn }, set: { _ in model.toggleHUD() })).menuShortcut(GamboraMenuSpec.fullscreen).disabled(!model.canToggleHUD)
        Menu("HUD Panels") {
            ForEach(HUDPanelID.allCases) { id in
                let toggle = Toggle(id.title, isOn: Binding(get: { hud.isAvailable(id) && hud.mode(id) != .hidden }, set: { _ in hud.toggle(id) }))
                    .disabled(model.tab != .play || !hud.isAvailable(id) || !hud.isOn && id != .chat)
                if let key = id.key { toggle.menuShortcut(GamboraMenuSpec.hudPanel(key)) } else { toggle }
            }
            Divider()
            Button("HUD Launcher") { hud.showLauncher() }.menuShortcut(GamboraMenuSpec.hudLauncher).disabled(model.tab != .play || !hud.isOn)
        }
        Menu("HUD Layout") {
            ForEach(HUDPreset.allCases) { preset in
                Toggle(preset.title, isOn: Binding(get: { preset == .classic ? !hud.isOn : hud.isOn && hud.layout.preset == preset }, set: { _ in
                    model.tab = .play
                    hud.apply(preset)
                }))
            }
            Divider()
            Button("Reset Layout") { hud.reset() }.menuShortcut(GamboraMenuSpec.resetLayout)
        }
        Divider()
        Toggle("Game Panel", isOn: $settings.values.showsHUD).disabled(hud.isOn)
        Toggle("Evaluation Bar", isOn: shows(.evaluation, $settings.values.showsEvaluation))
        Toggle("Move List", isOn: shows(.moves, $settings.values.showsMoves))
        Divider()
        Button(settings.values.audio.isOn ? "Mute Sounds" : "Unmute Sounds") { model.toggleSound() }.menuShortcut(GamboraMenuSpec.muteSounds)
        Divider()
        // From the old Board menu: appearance.
        Button("Flip Board") { shown.flip() }.menuShortcut(GamboraMenuSpec.flipBoard)
        Toggle("Coordinates", isOn: $settings.values.coordinates)
        Toggle("Reflections", isOn: $settings.values.reflections)
        Divider()
        Picker("Piece Set", selection: $settings.values.pieces) { ForEach(PieceSet.allCases) { Text($0.title).tag($0) } }
        Picker("Board Material", selection: $settings.values.board) { ForEach(BoardStyle.allCases) { Text($0.title).tag($0) } }
        Divider()
        // From the old Camera menu.
        Menu("Camera") {
            ForEach(CameraPreset.allCases) { preset in
                Button("\(preset.title) View") { shown.select(preset) }
                    .menuShortcut(GamboraMenuSpec.cameraPreset(preset))
                    .disabled(model.isTyping || model.showsNewGame || model.question != nil || model.showsMoveEntry || model.tab == .lan || model.tab == .ai)
            }
            Divider()
            Button("Zoom In") { shown.camera.zoom(by: 1.2); shown.invalidate() }.menuShortcut(GamboraMenuSpec.zoomIn)
            Button("Zoom Out") { shown.camera.zoom(by: 1 / 1.2); shown.invalidate() }.menuShortcut(GamboraMenuSpec.zoomOut)
            Button("Reset View") { shown.select(shown.blackAtBottom ? .black : .white) }.menuShortcut(GamboraMenuSpec.resetView)
        }
        Divider()
    }

    @ViewBuilder private var aiItems: some View {
        Button("Difficulty…") { model.tab = .ai }
        Picker("Level for Next Game", selection: $settings.values.tier) { ForEach(AITier.allCases) { Text($0.title).tag($0) } }
        Picker("Personality", selection: $settings.values.personality) { ForEach(Personality.allCases) { Text($0.title).tag($0) } }
        Picker("Thinking Time", selection: $settings.values.thinkingTime) {
            ForEach([0.5, 1.5, 3, 5, 10], id: \.self) { Text("\($0.formatted()) seconds").tag($0) }
            if ![0.5, 1.5, 3, 5, 10].contains(settings.values.thinkingTime) { Text("\(settings.values.thinkingTime.formatted()) seconds").tag(settings.values.thinkingTime) }
        }
        Divider()
        Button("Analyze Position") { model.tab = .ai; if model.hint == nil { model.requestHint() } }.menuShortcut(GamboraMenuSpec.analyze).disabled(!model.canHint)
    }

    @ViewBuilder private var multiplayerItems: some View {
        Button("Host LAN Match") { model.tab = .lan; model.hostMatch(side: model.hostSide, rules: model.hostRules) }.disabled(model.lan.engine != nil)
        Button("Join with Code…") { model.tab = .lan }.menuShortcut(GamboraMenuSpec.joinCode).disabled(model.lan.engine != nil)
        Button("Share Invite…") { if let code = model.lan.code { Invite.sheet(code, from: nil) } }.disabled(model.lan.engine?.role != .host)
        Divider()
        Button("Leave Match…") { model.requestLeave() }.disabled(model.lan.engine == nil)
    }

    @ViewBuilder private var replayPlaybackItems: some View {
        Button(replay.timeline.isPlaying ? "Pause" : "Play") { model.tab = .replay; replay.togglePlay() }.menuShortcut(GamboraMenuSpec.playPause).disabled(replay.timeline.count == 0)
        Button("Next Move") { replay.stepForward() }.menuShortcut(GamboraMenuSpec.nextMove).disabled(model.tab != .replay)
        Button("Previous Move") { replay.stepBack() }.menuShortcut(GamboraMenuSpec.previousMove).disabled(model.tab != .replay)
        Button("Branch & Play From Here") { replay.branch() }.menuShortcut(GamboraMenuSpec.branch).disabled(model.tab != .replay || replay.timeline.count == 0)
        Divider()
        Picker("Playback Speed", selection: Binding(get: { replay.timeline.speed }, set: { replay.setSpeed($0) })) {
            ForEach(ReplayTimeline.speeds, id: \.self) { Text($0 == 0.5 ? "0.5×" : "\(Int($0))×").tag($0) }
        }
    }

    /// In HUD mode the switches of the side panel act on the matching floating panel.
    private func shows(_ id: HUDPanelID, _ docked: Binding<Bool>) -> Binding<Bool> {
        hud.isOn ? Binding(get: { hud.mode(id) != .hidden }, set: { _ in hud.toggle(id) }) : docked
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct SettingsMenuItems: View {
    @ObservedObject var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        item("Appearance…", .appearance)
        item("Pieces…", .pieces)
        item("Board…", .board)
        item("Camera…", .camera)
        item("Audio…", .audio)
        item("Highlights…", .highlights)
        item("HUD…", .hud)
    }

    private func item(_ title: String, _ section: SettingsSection) -> some View {
        Button(title) {
            model.settingsSection = section
            openSettings()
        }
    }
}
