import GamboraAI
import GamboraCore
import GamboraRenderer
import SwiftUI

/// The full menu bar: Gambora, Game, Board, Camera, AI, Multiplayer, Replay, View and Settings.
public struct GamboraCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var board: BoardController
    @ObservedObject var replay: ReplayModel

    public init(model: AppModel) {
        self.model = model
        settings = model.settings
        board = model.board
        replay = model.replay
    }

    /// The board the camera menu acts on.
    private var shown: BoardController { model.tab == .replay ? model.replay.board : model.board }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .undoRedo) {}
        CommandGroup(replacing: .help) {}
        // SwiftUI allows ten builder entries, so the menus are grouped.
        Group {
            game
            boardMenu
            camera
            ai
        }
        Group {
            multiplayer
            replayMenu
            view
            CommandMenu("Settings") { SettingsMenuItems(model: model) }
        }
    }

    private var game: some Commands {
        CommandMenu("Game") {
            Button("New Game…") { model.showsNewGame = true }.keyboardShortcut("n")
            Button("Undo Move") { model.tab = .play; model.undo() }.keyboardShortcut("u").disabled(!model.canUndo)
            Button(model.hint == nil ? "Hint" : "Hide Hint") { model.tab = .play; model.requestHint() }.keyboardShortcut("h", modifiers: [.command, .shift]).disabled(!model.canHint)
            Button("Enter Move…") { model.beginMoveEntry() }.keyboardShortcut("k").disabled(!model.isPlayersTurn)
            Divider()
            if model.opponent == .lan { Button("Offer Draw") { model.offerDraw() }.disabled(model.game.isOver) }
            Button("Resign…") { model.requestResign() }.disabled(model.game.isOver || model.game.moves.isEmpty)
            Divider()
            Button("Copy Position (FEN)") { copy(model.game.position.fen) }
            Button("Copy Game (PGN)") { copy(PGN.export(model.game)) }.disabled(model.game.moves.isEmpty)
        }
    }

    private var boardMenu: some Commands {
        CommandMenu("Board") {
            Button("Flip Board") { shown.flip() }.keyboardShortcut("f", modifiers: [.command, .shift])
            Toggle("Coordinates", isOn: $settings.values.coordinates)
            Toggle("Reflections", isOn: $settings.values.reflections)
            Divider()
            Picker("Piece Set", selection: $settings.values.pieces) { ForEach(PieceSet.allCases) { Text($0.title).tag($0) } }
            Picker("Board Material", selection: $settings.values.board) { ForEach(BoardStyle.allCases) { Text($0.title).tag($0) } }
        }
    }

    private var camera: some Commands {
        CommandMenu("Camera") {
            ForEach(CameraPreset.allCases) { preset in
                Button("\(preset.title) View") { shown.select(preset) }
                    .keyboardShortcut(KeyEquivalent(Character(String(preset.rawValue))), modifiers: [])
                    .disabled(model.isTyping || model.showsNewGame || model.question != nil || model.showsMoveEntry || model.tab == .lan || model.tab == .ai)
            }
            Divider()
            Button("Zoom In") { shown.camera.zoom(by: 1.2); shown.invalidate() }.keyboardShortcut("+")
            Button("Zoom Out") { shown.camera.zoom(by: 1 / 1.2); shown.invalidate() }.keyboardShortcut("-")
            Button("Reset View") { shown.select(shown.blackAtBottom ? .black : .white) }.keyboardShortcut("0")
        }
    }

    private var ai: some Commands {
        CommandMenu("AI") {
            Button("Difficulty…") { model.tab = .ai }
            Picker("Level for Next Game", selection: $settings.values.tier) { ForEach(AITier.allCases) { Text($0.title).tag($0) } }
            Picker("Personality", selection: $settings.values.personality) { ForEach(Personality.allCases) { Text($0.title).tag($0) } }
            Picker("Thinking Time", selection: $settings.values.thinkingTime) {
                ForEach([0.5, 1.5, 3, 5, 10], id: \.self) { Text("\($0.formatted()) seconds").tag($0) }
                if ![0.5, 1.5, 3, 5, 10].contains(settings.values.thinkingTime) { Text("\(settings.values.thinkingTime.formatted()) seconds").tag(settings.values.thinkingTime) }
            }
            Divider()
            Button("Analyze Position") { model.tab = .ai; if model.hint == nil { model.requestHint() } }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(!model.canHint)
        }
    }

    private var multiplayer: some Commands {
        CommandMenu("Multiplayer") {
            Button("Host LAN Match") { model.tab = .lan; model.hostMatch(side: .white, minutes: settings.values.clockMinutes) }.disabled(model.lan.engine != nil)
            Button("Join with Code…") { model.tab = .lan }.keyboardShortcut("j").disabled(model.lan.engine != nil)
            Button("Share Invite…") { if let code = model.lan.code { Invite.sheet(code, from: nil) } }.disabled(model.lan.engine?.role != .host)
            Divider()
            Button("Leave Match…") { model.requestLeave() }.disabled(model.lan.engine == nil)
        }
    }

    private var replayMenu: some Commands {
        CommandMenu("Replay") {
            Button("Open Replay Studio") { model.tab = .replay }.keyboardShortcut("r")
            Button("Classics") { model.tab = .replay; replay.show(.classics) }.disabled(replay.classics.isEmpty)
            Button("My Games") { model.tab = .replay; replay.show(.mine) }
            Divider()
            Button(replay.timeline.isPlaying ? "Pause" : "Play") { model.tab = .replay; replay.togglePlay() }.keyboardShortcut("p").disabled(replay.timeline.count == 0)
            Button("Next Move") { replay.stepForward() }.keyboardShortcut(.rightArrow, modifiers: .command).disabled(model.tab != .replay)
            Button("Previous Move") { replay.stepBack() }.keyboardShortcut(.leftArrow, modifiers: .command).disabled(model.tab != .replay)
            Button("Branch & Play From Here") { replay.branch() }.keyboardShortcut("b").disabled(model.tab != .replay || replay.timeline.count == 0)
            Divider()
            Button("Copy Classic to My Games") { replay.copyToMyGames() }.disabled(replay.classic == nil || model.tab != .replay)
            Button("Import PGN…") { model.tab = .replay; replay.importPGN() }.keyboardShortcut("o")
            Button("Export PGN…") { if let game = replay.current { replay.export(game) } }.keyboardShortcut("e").disabled(replay.current == nil)
        }
    }

    private var view: some Commands {
        CommandGroup(before: .toolbar) {
            Toggle("Game Panel", isOn: $settings.values.showsHUD)
            Toggle("Evaluation Bar", isOn: $settings.values.showsEvaluation)
            Toggle("Move List", isOn: $settings.values.showsMoves)
            Divider()
            Button(settings.values.audio.isOn ? "Mute Sounds" : "Unmute Sounds") { model.toggleSound() }.keyboardShortcut("m", modifiers: [.command, .shift])
            Divider()
        }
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
    }

    private func item(_ title: String, _ section: SettingsSection) -> some View {
        Button(title) {
            model.settingsSection = section
            openSettings()
        }
    }
}
