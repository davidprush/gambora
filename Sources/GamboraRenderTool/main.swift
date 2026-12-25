import AppKit
import GamboraCore
import GamboraRenderer

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "renders")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func save(_ image: CGImage, _ name: String) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    try rep.representation(using: .png, properties: [:])!.write(to: out.appending(path: name))
}

let started = Date()
let renderer = try SceneRenderer()
print("renderer ready in", Date().timeIntervalSince(started))
var game = Game()
for san in "e4 e5 Nf3 Nc6 Bb5 a6 Ba4 Nf6 O-O Be7 Re1 b5 Bb3 d6 c3 O-O h3 Nb8 d4 Nbd7".split(separator: " ") { game.play(san: String(san)) }
var scene = BoardScene(game.position)
let f3 = Squares.parse("f3")!
scene.mark(f3, .selected)
for m in game.position.legalMoves(from: f3) { scene.mark(m.to, m.isCapture ? .capture : .move) }
scene.mark(game.lastMove!.from, .lastMove)
scene.mark(game.lastMove!.to, .lastMove)
for preset in CameraPreset.allCases {
    if preset == .free { scene.arc = HintArc(from: f3, to: Squares.parse("e5")!) }
    try save(renderer.image(scene, camera: OrbitCamera(preset: preset), width: 1600, height: 1000), "board-\(preset.rawValue).png")
}
var knight = BoardScene()
for (i, kind) in PieceKind.allCases.enumerated() { try save(renderer.portrait(Piece(.white, kind), style: RenderStyle(), size: 512), "p\(i).png") }
try save(renderer.portrait(Piece(.black, .knight), style: RenderStyle(), size: 512), "p6.png")
try save(renderer.portrait(Piece(.black, .king), style: RenderStyle(), size: 512), "p7.png")
for (i, set) in PieceSet.allCases.enumerated() {
    for (j, board) in BoardStyle.allCases.enumerated() where i == j || i == 3 && j == 0 || i == 0 && j > 0 {
        var style = RenderStyle()
        style.pieces = set
        style.board = board
        style.isLight = i == 0 && j == 1 || i == 2
        try save(renderer.image(scene, camera: OrbitCamera(preset: .free), style: style, width: 1200, height: 760), "v\(i)\(j).png")
    }
}
