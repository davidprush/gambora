import AppKit
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraRenderer
import GamboraReplay
import GamboraUI
import SwiftUI

@MainActor
enum V150Pictures {
    static func run(_ target: URL) throws {
        WindowPictures.folder = target
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        try RendererStore.shared.loadNow()

        let midGame = makeMiddleGame()
        let found = ChessAI(tableBits: 16).analyse(midGame.position, nodes: 80_000)!

        for (theme, suffix) in [(ThemeMode.dark, "dark"), (.light, "light")] {
            // 1. Regression: 1.4.0 Play screen (Blue default, 8-move Ruy Lopez position synced to board)
            let play = try makeModel(theme: theme)
            play.stage(game: midGame, evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            try WindowPictures.window(RootView(model: play), "g150b17-real-regression-play-blue-\(suffix)", theme)

            // 2. Regression: AI Opponent screen (Blue default, Sparring hidden)
            let ai = try makeModel(theme: theme)
            ai.tab = .ai
            try WindowPictures.window(RootView(model: ai), "g150b17-real-regression-ai-blue-\(suffix)", theme)

            // 3. Tailscale Connect screen
            let tsConnect = try makeModel(theme: theme)
            tsConnect.tab = .lan
            tsConnect.lanShowsTailscale = true
            tsConnect.lan.approvedPeers.approve(label: "Kid's Mac", address: "peer-mac.tailnet.ts.net", kind: .always)
            try WindowPictures.window(RootView(model: tsConnect), "g150b17-real-tailscale-connect-blue-\(suffix)", theme)

            // 4. Tailscale Peer Approval screen
            let tsApprove = try makeModel(theme: theme)
            tsApprove.tab = .lan
            tsApprove.lanShowsTailscale = true
            tsApprove.lan.approvedPeers.approve(label: "Kid's Mac", address: "peer-mac.tailnet.ts.net", kind: .always)
            tsApprove.lan.stagePendingPeerForPreview(label: "Guest Mac", address: "host-two.tailnet.ts.net")
            try WindowPictures.window(RootView(model: tsApprove), "g150b17-real-tailscale-approval-blue-\(suffix)", theme)

            // 5. Family Album screen (Replay Studio -> Family, jumped to move 8)
            let album = try makeModel(theme: theme)
            let p0 = album.profiles.db.profiles[0]
            let p1 = album.profiles.db.profiles[1]
            let famGame = ArchivedGame(
                title: "Dad vs Kid",
                game: midGame,
                white: "Dad",
                black: "Kid",
                event: "Remote match",
                whiteProfileID: p0.id,
                blackProfileID: p1.id,
                familyNote: "Great knight fork on move 12!",
                isFavourite: true,
                isRemoteMatch: true
            )
            try album.replay.store?.save(famGame)
            album.replay.refresh()
            album.replay.show(.familyAlbum)
            album.replay.open(famGame.id, ply: midGame.moves.count)
            album.tab = .replay
            try WindowPictures.window(RootView(model: album), "g150b17-real-family-album-blue-\(suffix)", theme)

            // 6. Play Together with voice-free emotes (Classic layout)
            let emotesModel = try makeModel(theme: theme)
            emotesModel.stage(game: midGame, evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            emotesModel.stageRemoteEmotePreview(emote: .clap, latencyMs: 62)
            try WindowPictures.window(RootView(model: emotesModel), "g150b17-real-emotes-blue-\(suffix)", theme)

            // 7. Play Together with voice-free emotes (Fullscreen HUD layout)
            let hudEmotes = try makeModel(theme: theme)
            hudEmotes.stage(game: midGame, evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            hudEmotes.stageRemoteEmotePreview(emote: .wave, latencyMs: 54)
            hudEmotes.hud.setOn(true)
            try WindowPictures.window(RootView(model: hudEmotes), "g150b17-real-hud-emotes-blue-\(suffix)", theme)
        }
    }

    private static func makeModel(theme: ThemeMode) throws -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-v150-render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let settings = AppSettings(defaults: nil)
        settings.values.theme = theme
        settings.values.accent = .blue
        settings.values.hasSeenIntro = true
        let store = try ArchiveStore(folder: dir.appending(path: "archive"))
        return AppModel(settings: settings, archive: store, quiet: true)
    }

    private static func makeMiddleGame() -> Game {
        var game = Game()
        for san in ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5", "Bb3", "d6", "c3", "O-O"] {
            if let move = game.position.move(san: san) { _ = game.play(move) }
        }
        return game
    }
}
