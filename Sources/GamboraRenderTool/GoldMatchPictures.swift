import AppKit
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraReplay
import GamboraUI
import SwiftUI

/// Same scenes as the 1.3.0 picture pipeline, rendered with the optional Gold accent.
@MainActor
enum GoldMatchPictures {
    static func run(_ target: URL) throws {
        WindowPictures.folder = target
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        try RendererStore.shared.loadNow()
        let game = WindowPictures.middleGame()
        let found = ChessAI(tableBits: 18).analyse(game.position, nodes: 400_000)!
        for (theme, suffix) in [(ThemeMode.dark, "dark"), (.light, "light")] {
            func model() throws -> AppModel {
                let app = try WindowPictures.model(theme)
                app.settings.values.accent = .gold
                app.hud.reducesTransparency = false
                return app
            }
            let play = try model()
            play.stage(game: game, opponent: .computer, selection: Squares.parse("f3"), evaluation: (found.score, found.depth, nil), clocks: (522, 555), other: "Player 2")
            play.stagedLatency = 4.8
            try WindowPictures.window(RootView(model: play), "v140-goldmatch-classic-docked-\(suffix)", theme)

            let play2 = try model()
            play2.stage(game: game, selection: Squares.parse("f3"), evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            try WindowPictures.window(RootView(model: play2), "v140-goldmatch-play-\(suffix)", theme)

            let settings = try model()
            settings.settingsSection = .appearance
            try WindowPictures.window(SettingsView(model: settings), "v140-goldmatch-settings-appearance-\(suffix)", theme, size: CGSize(width: 720, height: 540))

            let fork = try model()
            let tactic = Game(start: Position(fen: "4k2r/1q3ppp/p7/1p6/4N3/8/PP3PPP/3R2K1 w - - 0 24")!)
            let best = ChessAI(tableBits: 18).analyse(tactic.position, nodes: 200_000)!
            fork.stage(game: tactic, hint: Hint(position: tactic.position, result: best), evaluation: (best.score, best.depth, best.mateIn))
            fork.tab = .ai
            try WindowPictures.window(RootView(model: fork), "v140-goldmatch-ai-\(suffix)", theme)

            let classics = try model()
            classics.tab = .replay
            classics.replay.show(.classics)
            let g = classics.replay.classics.first { $0.year == "1999" }!
            classics.replay.open(g.id, ply: 0)
            classics.replay.jump(to: g.moments[0].ply)
            try WindowPictures.window(RootView(model: classics), "v140-goldmatch-replay-classics-\(suffix)", theme)

            let host = try model()
            host.tab = .lan
            host.lan.stage(nearby: [])
            host.hostRules.timeControl = TimeControl(minutes: 10, increment: 5)
            try WindowPictures.window(RootView(model: host), "v140-goldmatch-lan-host-setup-\(suffix)", theme)
        }
        print("Rendered gold matched suite to \(target.path)")
    }
}
