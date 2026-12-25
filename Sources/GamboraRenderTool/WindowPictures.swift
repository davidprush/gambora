import AppKit
import GamboraAI
import GamboraCore
import GamboraNet
import GamboraRenderer
import GamboraReplay
import GamboraUI
import SwiftUI

/// Renders the real views and boards to PNG files.
@MainActor
enum WindowPictures {
    static var folder = URL(fileURLWithPath: ".")

    static func run(_ target: URL) throws {
        folder = target
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        try RendererStore.shared.loadNow()
        try boards(RendererStore.shared.renderer!)
        try windows()
    }

    /// The Audio page and the classics, as separate files for version 1.1.
    static func runNew(_ target: URL) throws {
        folder = target
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.accessory)
        try RendererStore.shared.loadNow()
        for (theme, suffix) in [(ThemeMode.dark, "dark"), (.light, "light")] {
            let app = try model(theme)
            app.settingsSection = .audio
            try window(SettingsView(model: app), "settings-audio-v110-\(suffix)", theme, size: CGSize(width: 720, height: 540))
            app.settings.values.audio.profile = .slate
            app.settings.values.audio.volume = 0.6
            app.settings.values.audio.alerts.volume = 0.5
            app.settings.values.audio.clock.isOn = false
            try window(SettingsView(model: app), "settings-audio-adjusted-v110-\(suffix)", theme, size: CGSize(width: 720, height: 540))
            app.tab = .replay
            app.replay.show(.classics)
            let game = app.replay.classics.first { $0.year == "1999" }!
            app.replay.open(game.id, ply: 0)
            app.replay.jump(to: game.moments[0].ply)
            try window(RootView(model: app), "window-replay-classics-v110-\(suffix)", theme)
            try window(RootView(model: app), "window-replay-classics-minimum-v110-\(suffix)", theme, size: CGSize(width: 1100, height: 720))
            app.replay.show(.mine)
            try window(RootView(model: app), "window-replay-mygames-v110-\(suffix)", theme)
            // The reported case: the pawn on f2 stands in front of f3, and f3 is lit under the pointer.
            let position = Position(fen: "rnbqkb1r/ppp1pppp/5n2/8/4B3/8/PPPP1PPP/RNBQK1NR w KQkq - 0 1")!
            app.tab = .play
            app.stage(game: Game(start: position), opponent: .local, selection: Squares.parse("e4"))
            try window(RootView(model: app), "window-play-occluded-v110-\(suffix)", theme)
        }
    }

    static func middleGame() -> Game {
        var game = Game()
        for san in "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3 Nb8 d4 Nbd7".split(separator: " ") { game.play(san: String(san)) }
        return game
    }

    // MARK: Boards

    static func boards(_ renderer: SceneRenderer) throws {
        let game = middleGame(), f3 = Squares.parse("f3")!
        var scene = BoardScene(game.position)
        scene.mark(f3, .selected)
        for move in game.position.legalMoves(from: f3) { scene.mark(move.to, move.isCapture ? .capture : .move) }
        func save(_ name: String, _ scene: BoardScene, _ camera: OrbitCamera, _ style: RenderStyle = RenderStyle(), black: Bool = false) throws {
            let image = try renderer.image(scene, camera: camera, style: style, blackAtBottom: black, width: 1920, height: 1200)
            try savePNG(NSBitmapImageRep(cgImage: image), folder.appending(path: name + ".png"))
        }
        for (preset, name) in [(CameraPreset.white, "white"), (.black, "black"), (.overhead, "overhead"), (.cinematic, "cinematic"), (.free, "free")] {
            try save("board-\(preset.rawValue)-\(name)", scene, OrbitCamera(preset: preset), black: preset == .black)
        }
        // A knight leaping into a capture, half way and near the end.
        let leap = game.position.move(uci: "f3e5")!
        for (name, progress) in [("leap", 0.45), ("capture", 0.82)] {
            var flying = BoardScene(before: game.position, move: leap, progress: progress)
            flying.arc = HintArc(from: leap.from, to: leap.to)
            var camera = OrbitCamera(preset: .free)
            camera.zoom(by: 1.25)
            for _ in 0..<600 { camera.update(1 / 60) }
            try save("motion-knight-\(name)", flying, camera)
        }
        let promotion = Position(fen: "3n2k1/2P2ppp/8/8/8/8/5PPP/6K1 w - - 0 1")!
        try save("motion-promotion", BoardScene(before: promotion, move: promotion.move(uci: "c7d8q")!, progress: 0.9), OrbitCamera(preset: .white))
        let castle = Position(fen: "r3k2r/pppq1ppp/2np1n2/2b1p1B1/2B1P1b1/2NP1N2/PPPQ1PPP/R3K2R w KQkq - 0 8")!
        try save("motion-castling", BoardScene(before: castle, move: castle.move(uci: "e1g1")!, progress: 0.55), OrbitCamera(preset: .white))
        var check = Game()
        for san in ["f3", "e5", "g4", "Qh4"] { check.play(san: san) }
        var mated = BoardScene(check.position)
        mated.mark(check.position.kingSquare(.white), .check)
        try save("board-checkmate", mated, OrbitCamera(preset: .white))
        for (pieces, board, light) in [(PieceSet.brass, BoardStyle.slate, false), (.crystal, .maple, false), (.wood, .maple, true), (.staunton, .slate, true)] {
            var style = RenderStyle()
            style.pieces = pieces
            style.board = board
            style.isLight = light
            try save("material-\(pieces.rawValue)-\(board.rawValue)-\(light ? "light" : "dark")", scene, OrbitCamera(preset: .free), style)
        }
    }

    // MARK: Windows

    static func model(_ theme: ThemeMode) throws -> AppModel {
        let settings = AppSettings(defaults: nil)
        settings.values.theme = theme
        settings.values.tier = .master
        let place = FileManager.default.temporaryDirectory.appending(path: "gambora-pictures-" + UUID().uuidString)
        return AppModel(settings: settings, archive: try ArchiveStore(folder: place), quiet: true)
    }

    static func windows() throws {
        for theme in [ThemeMode.dark, .light] {
            let suffix = theme.rawValue
            let game = middleGame(), engine = ChessAI(tableBits: 18)
            let found = engine.analyse(game.position, nodes: 400_000)!

            let play = try model(theme)
            play.stage(game: game, selection: Squares.parse("f3"), evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            try window(RootView(model: play), "window-play-\(suffix)", theme)
            play.stage(game: game, hint: Hint(position: game.position, result: found), evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            try window(RootView(model: play), "window-hint-\(suffix)", theme)
            try window(RootView(model: play), "window-play-minimum-\(suffix)", theme, size: CGSize(width: 1100, height: 720))

            let promotion = try model(theme)
            let race = Game(start: Position(fen: "3n2k1/2P2ppp/8/8/8/8/5PPP/6K1 w - - 0 1")!)
            let raced = engine.analyse(race.position, nodes: 400_000)!
            promotion.stage(game: race, selection: Squares.parse("c7"), evaluation: (raced.score, raced.depth, raced.mateIn))
            var hit = OrbitCamera.Hit()
            hit.board = Squares.parse("c8")
            promotion.click(hit)
            try window(RootView(model: promotion), "window-promotion-\(suffix)", theme)

            let ended = try model(theme)
            var mate = Game()
            for san in ["e4", "e5", "Qh5", "Nc6", "Bc4", "Nf6"] { mate.play(san: san) }
            ended.stage(game: mate)
            ended.play(ended.game.position.move(san: "Qxf7#")!)
            try window(RootView(model: ended), "window-result-\(suffix)", theme)

            let fork = try model(theme)
            let tactic = Game(start: Position(fen: "4k2r/1q3ppp/p7/1p6/4N3/8/PP3PPP/3R2K1 w - - 0 24")!)
            let best = engine.analyse(tactic.position, nodes: 200_000)!
            fork.stage(game: tactic, hint: Hint(position: tactic.position, result: best), evaluation: (best.score, best.depth, best.mateIn))
            fork.tab = .ai
            try window(RootView(model: fork), "window-ai-\(suffix)", theme)
            fork.tab = .play
            try window(RootView(model: fork), "window-fork-\(suffix)", theme)

            let lan = try model(theme)
            lan.tab = .lan
            try window(RootView(model: lan), "window-lan-start-\(suffix)", theme)
            lan.lan.host(code: MatchCode("GMB-4829KX")!, name: "Rowan", side: .white, minutes: 10, advertise: false)
            try window(RootView(model: lan), "window-lan-host-\(suffix)", theme)
            lan.lan.leave()
            lan.lan.stage(problem: .denied)
            try window(RootView(model: lan), "window-lan-permission-\(suffix)", theme)
            lan.lan.stage(problem: nil)

            let lost = try model(theme)
            lost.stage(game: game, opponent: .lan, evaluation: (found.score, found.depth, nil), clocks: (522, 555), interruption: .left)
            try window(RootView(model: lost), "window-opponent-left-\(suffix)", theme)
            play.stage(game: game, evaluation: (found.score, found.depth, nil), clocks: (522, 555))
            play.request(opponent: .computer, side: .white, minutes: 0)
            try window(RootView(model: play), "window-confirm-\(suffix)", theme)
            play.answer(.cancel)
            play.beginMoveEntry()
            try window(RootView(model: play), "window-enter-move-\(suffix)", theme)

            let replay = try model(theme)
            replay.tab = .replay
            let sample = replay.replay.games[0]
            let count = try sample.game().moves.count
            replay.replay.open(sample.id, ply: count / 2)
            replay.replay.jump(to: captureIndex(try sample.game(), after: count / 2) + 1)
            try window(RootView(model: replay), "window-replay-\(suffix)", theme)
            try window(RootView(model: replay), "window-replay-minimum-\(suffix)", theme, size: CGSize(width: 1100, height: 720))

            let options = try model(theme)
            for section in SettingsSection.allCases {
                options.settingsSection = section
                try window(SettingsView(model: options), "settings-\(section.rawValue)-\(suffix)", theme, size: CGSize(width: 720, height: 540))
            }
            try window(NewGameSheet(model: options, settings: options.settings), "sheet-new-game-\(suffix)", theme, size: CGSize(width: 540, height: 330))
        }
    }

    private static func captureIndex(_ game: Game, after start: Int) -> Int {
        (start..<game.moves.count).first { game.moves[$0].captured != nil && game.moves[$0].piece.kind != .pawn } ?? start
    }

    static func window<Content: View>(_ view: Content, _ name: String, _ theme: ThemeMode, size: CGSize = CGSize(width: 1440, height: 872)) throws {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: 0), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = name.hasPrefix("settings") ? "Settings" : "Gambora"
        window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view.environment(\.stillBoard, true).frame(width: size.width, height: size.height))
        hosting.sizingOptions = []
        window.contentView = hosting
        window.setContentSize(size)
        window.orderFront(nil)
        for _ in 0..<6 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        window.layoutIfNeeded()
        let frame = window.contentView!.superview!
        let bounds = frame.bounds
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = bounds.size
        frame.cacheDisplay(in: bounds, to: rep)
        try savePNG(rep, folder.appending(path: name + ".png"))
        window.orderOut(nil)
        window.close()
    }
}
