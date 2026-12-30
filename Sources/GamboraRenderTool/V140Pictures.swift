import AppKit
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraRenderer
import GamboraReplay
import GamboraUI
import Metal
import SwiftUI

@MainActor
enum V140Pictures {
    static func run(_ target: URL) throws {
        WindowPictures.folder = target
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        try RendererStore.shared.loadNow()
        let renderer = RendererStore.shared.renderer!

        // 1. Real Metal Explorer + Foreststone board renders (Light & Dark)
        let explorerPos = Position(fen: "r1bqk2r/pppp1ppp/2n2n2/1B2p3/4P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 5 4")!
        var explorerScene = BoardScene(explorerPos)
        explorerScene.marks[Squares.parse("b5")!] = [.lastMove, .coachSuggested]
        explorerScene.marks[Squares.parse("e8")!] = [.check]
        let cam = OrbitCamera(preset: .white)
        for (isLight, suffix) in [(false, "dark"), (true, "light")] {
            var style = RenderStyle()
            style.pieces = .explorer
            style.board = .foreststone
            style.shadows = .high
            style.isLight = isLight
            let cg = try renderer.image(explorerScene, camera: cam, style: style, width: 2400, height: 1500)
            let rep = NSBitmapImageRep(cgImage: cg)
            try savePNG(rep, target.appending(path: "v140-explorer-board-\(suffix).png"))
        }

        // 2. Real app windows in Light & Dark, Blue & Gold
        let midGame = makeMiddleGame()
        let found = ChessAI(tableBits: 16).analyse(midGame.position, nodes: 80_000)!

        for (theme, suffix) in [(ThemeMode.dark, "dark"), (.light, "light")] {
            for (accent, accName) in [(AccentChoice.blue, "blue"), (.gold, "gold")] {
                // Play screen (Classic Docked — same setup as 1.3.0 for exact pixel diff!)
                let play = try makeModel(theme: theme, accent: accent)
                play.stage(game: midGame, evaluation: (found.score, found.depth, nil), clocks: (522, 555))
                try WindowPictures.window(RootView(model: play), "v140-play-\(accName)-\(suffix)", theme)

                // Settings -> Appearance (showing Blue/Gold Accent picker)
                let opts = try makeModel(theme: theme, accent: accent)
                opts.settingsSection = .appearance
                try WindowPictures.window(SettingsView(model: opts), "v140-settings-appearance-\(accName)-\(suffix)", theme, size: CGSize(width: 720, height: 540))

                // AI Opponent (gold checks that a saved Sparring setting still renders as Classic)
                let ai = try makeModel(theme: theme, accent: accent)
                ai.tab = .ai
                if accName == "gold" { ai.settings.values.sparring.isEnabled = true }
                try WindowPictures.window(RootView(model: ai), "v140-ai-\(accName)-\(suffix)", theme)

                // Coach blunder warning (real engine analysis on Qxd5!)
                let coach = try makeModel(theme: theme, accent: accent)
                coach.settings.values.coachMode = .guided
                let coachPos = Position(fen: "r2q1rk1/ppp2ppp/2n1b3/3p4/8/2NQBN2/PPP2PPP/R4RK1 w - - 0 1")!
                coach.start(opponent: .local, side: .white, minutes: 0, from: Game(start: coachPos))
                _ = coach.evaluateCandidateForCoach(coachPos.move(san: "Qxd5")!, mode: .guided, bestNodes: 40_000, candidateNodes: 30_000)
                try WindowPictures.window(RootView(model: coach), "v140-coach-blunder-\(accName)-\(suffix)", theme)

                // Learn tab (Puzzles)
                let learn = try makeModel(theme: theme, accent: accent)
                learn.tab = .learn
                try WindowPictures.window(RootView(model: learn), "v140-learn-puzzles-\(accName)-\(suffix)", theme)

                // Pass & Play setup sheet
                let pp = try makeModel(theme: theme, accent: accent)
                try WindowPictures.window(PassPlaySetupSheet(model: pp), "v140-pass-play-setup-\(accName)-\(suffix)", theme, size: CGSize(width: 660, height: 560))

                if accName == "blue" {
                    // Existing 1.3.0 screens in Blue for pixel-diff verification
                    opts.settingsSection = .audio
                    try WindowPictures.window(SettingsView(model: opts), "v140-settings-audio-blue-\(suffix)", theme, size: CGSize(width: 720, height: 540))
                    opts.settingsSection = .camera
                    try WindowPictures.window(SettingsView(model: opts), "v140-settings-camera-blue-\(suffix)", theme, size: CGSize(width: 720, height: 540))

                    let lan = try makeModel(theme: theme, accent: .blue)
                    lan.tab = .lan
                    try WindowPictures.window(RootView(model: lan), "v140-lan-blue-\(suffix)", theme)

                    // Replay Classics
                    let repClassics = try makeModel(theme: theme, accent: .blue)
                    repClassics.tab = .replay
                    repClassics.replay.show(.classics)
                    if let g = repClassics.replay.classics.first(where: { $0.year == "1999" }) {
                        repClassics.replay.open(g.id, ply: 0)
                        repClassics.replay.jump(to: g.moments[0].ply)
                    }
                    try WindowPictures.window(RootView(model: repClassics), "v140-replay-classics-blue-\(suffix)", theme)

                    // Replay Post-Game Review with real GameAnalysis
                    let repReview = try makeModel(theme: theme, accent: .blue)
                    repReview.tab = .replay
                    repReview.replay.show(.mine)
                    var reviewed = Game()
                    for san in ["e4", "e5", "Qh5", "Ke7", "Qxe5#"] { _ = reviewed.play(san: san) }
                    let analysis = GameAnalysis.run(reviewed, nodes: 10_000)
                    let arch = ArchivedGame(title: "Family Review", game: reviewed, white: "Explorer", black: "Parent", analysis: analysis)
                    try repReview.replay.store?.save(arch)
                    repReview.replay.refresh()
                    repReview.replay.open(arch.id, ply: 3)
                    try WindowPictures.window(RootView(model: repReview), "v140-replay-review-blue-\(suffix)", theme)
                }
            }
        }
        print("Rendered v140 suite to \(target.path)")
    }

    static func runBench() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try RendererStore.shared.loadNow()
        let renderer = RendererStore.shared.renderer!
        let pos = Position(fen: "r1bq1rk1/ppp2ppp/2np1n2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQ1RK1 w - - 0 7")!

        func measure(_ label: String, pieces: PieceSet, board: BoardStyle, annotations: Bool, glassPanels: Int) throws {
            var style = RenderStyle()
            style.pieces = pieces
            style.board = board
            style.shadows = .high
            style.reflections = true
            style.isLight = false

            var scene = BoardScene(pos)
            if annotations {
                scene.marks[Squares.parse("c4")!] = [.coachSuggested]
                scene.marks[Squares.parse("f7")!] = [.coachRisky]
            }
            var panels: [GlassPane] = []
            for i in 0..<glassPanels {
                let x = CGFloat(20 + (i % 5) * 240)
                let y = CGFloat(20 + (i / 5) * 380)
                panels.append(GlassPane(id: "p\(i)", rect: CGRect(x: x, y: y, width: 200, height: 150), radius: 14, blur: 30, limit: 0.2, isLight: false, strength: 1))
            }

            // Warmup 30 frames
            var cam = OrbitCamera(preset: .white)
            for _ in 0..<30 {
                cam.orbit(dx: 2.0, dy: 0)
                _ = cam.update(1.0 / 60.0)
                _ = try renderer.benchmarkFrame(scene, camera: cam, style: style, width: 2560, height: 1600, glass: panels)
            }

            var runMedGPU: [Double] = []
            var runP95GPU: [Double] = []
            var runMedWall: [Double] = []
            for _ in 0..<3 {
                var gpus: [Double] = []
                var walls: [Double] = []
                gpus.reserveCapacity(600)
                walls.reserveCapacity(600)
                for _ in 0..<600 {
                    cam.orbit(dx: 1.5, dy: 0)
                    _ = cam.update(1.0 / 60.0)
                    let m = try renderer.benchmarkFrame(scene, camera: cam, style: style, width: 2560, height: 1600, glass: panels)
                    gpus.append(m.gpuMs)
                    walls.append(m.wallMs)
                }
                gpus.sort()
                walls.sort()
                runMedGPU.append(gpus[gpus.count / 2])
                runP95GPU.append(gpus[Int(Double(gpus.count) * 0.95)])
                runMedWall.append(walls[walls.count / 2])
            }
            runMedGPU.sort()
            runP95GPU.sort()
            runMedWall.sort()
            print(String(format: "BENCH %-36s gpu_med=%.2f ms  gpu_p95=%.2f ms  wall_med=%.2f ms",
                         label, runMedGPU[1], runP95GPU[1], runMedWall[1]))
        }

        try measure("Classic Default (Staunton+Walnut)", pieces: .staunton, board: .walnut, annotations: false, glassPanels: 0)
        try measure("Explorer+Foreststone+Annotations", pieces: .explorer, board: .foreststone, annotations: true, glassPanels: 0)
        try measure("Worst Case (10 HUD 30pt+Explorer)", pieces: .explorer, board: .foreststone, annotations: true, glassPanels: 10)
    }

    private static func makeModel(theme: ThemeMode, accent: AccentChoice) throws -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appending(path: "gambora-pic-\(UUID().uuidString)")
        let store = try ArchiveStore(folder: dir, seedSamples: true)
        let settings = AppSettings(defaults: nil)
        settings.values.theme = theme
        settings.values.accent = accent
        let app = AppModel(settings: settings, archive: store, quiet: true)
        app.board.reducesMotion = true
        return app
    }

    private static func makeMiddleGame() -> Game {
        var g = Game()
        for m in ["e4", "e5", "Nf3", "Nc6", "Bc4", "Bc5", "c3", "Nf6", "d3", "d6", "O-O", "O-O"] { _ = g.play(san: m) }
        return g
    }
}
