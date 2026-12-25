import CoreGraphics
import GamboraCore
import Metal
import simd
import XCTest
@testable import GamboraRenderer

final class RendererTests: XCTestCase {
    private static let shared = Result { try SceneRenderer() }

    private func renderer() throws -> SceneRenderer {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        return try Self.shared.get()
    }

    private func pixels(_ image: CGImage) -> [UInt8] { Array(image.dataProvider!.data! as Data) }

    private func difference(_ a: CGImage, _ b: CGImage) -> Double {
        let x = pixels(a), y = pixels(b)
        return zip(x, y).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(x.count)
    }

    // MARK: Pictures

    func testEveryCameraDrawsADifferentFullPicture() throws {
        let renderer = try renderer()
        XCTAssertEqual(SceneRenderer.samples, 4)
        var images = [CGImage]()
        for preset in CameraPreset.allCases {
            let image = try renderer.image(BoardScene(.start), camera: OrbitCamera(preset: preset), blackAtBottom: preset == .black, width: 480, height: 300)
            XCTAssertEqual(image.width, 480)
            XCTAssertGreaterThan(Set(pixels(image)).count, 150, "\(preset) looks blank")
            for other in images { XCTAssertGreaterThan(difference(image, other), 3, "\(preset) repeats another view") }
            images.append(image)
        }
    }

    func testMaterialsLightAndMarksChangeThePicture() throws {
        let renderer = try renderer()
        let camera = OrbitCamera(preset: .free)
        func draw(_ scene: BoardScene = BoardScene(.start), _ change: (inout RenderStyle) -> Void = { _ in }) throws -> CGImage {
            var style = RenderStyle()
            change(&style)
            return try renderer.image(scene, camera: camera, style: style, width: 480, height: 300)
        }
        let plain = try draw()
        XCTAssertEqual(difference(plain, try draw()), 0, "The same scene must draw the same pixels")
        for pieces in PieceSet.allCases where pieces != .staunton { XCTAssertGreaterThan(difference(plain, try draw { $0.pieces = pieces }), 0.4) }
        for board in BoardStyle.allCases where board != .walnut { XCTAssertGreaterThan(difference(plain, try draw { $0.board = board }), 2) }
        XCTAssertGreaterThan(difference(plain, try draw { $0.isLight = true }), 10)
        var marked = BoardScene(.start)
        marked.mark(Squares.parse("e4")!, .move)
        marked.mark(Squares.parse("e2")!, .selected)
        marked.arc = HintArc(from: Squares.parse("g1")!, to: Squares.parse("f3")!)
        XCTAssertGreaterThan(difference(plain, try draw(marked)), 0.05)
    }

    func testPortraitHasATransparentGround() throws {
        let data = pixels(try renderer().portrait(Piece(.white, .queen), style: RenderStyle(), size: 128))
        XCTAssertEqual(data[3], 0)
        let middle = (64 * 128 + 64) * 4
        XCTAssertGreaterThan(data[middle + 3], 240)
    }

    func testFrameTimeAtRetinaSize() throws {
        let renderer = try renderer()
        let camera = OrbitCamera()
        _ = try renderer.image(BoardScene(.start), camera: camera, width: 2560, height: 1600)
        var times = [Double]()
        for shadows in ShadowQuality.allCases {
            var style = RenderStyle()
            style.shadows = shadows
            var spent = [Double]()
            for _ in 0..<12 {
                _ = try renderer.image(BoardScene(.start), camera: camera, style: style, width: 2560, height: 1600)
                spent.append(renderer.lastGPUTime)
            }
            times.append(spent.sorted()[6])
        }
        print("GPU ms per 2560 x 1600 frame, by shadow quality: " + times.map { String(format: "%.1f", $0 * 1000) }.joined(separator: ", "))
        XCTAssertLessThan(times.max()!, 1.0 / 30)
    }

    /// Frames in a row, as on a moving display: camera turning, three frames under way, 2560 x 1600 with high shadows.
    func testSustainedFrameTime() throws {
        let renderer = try renderer()
        var game = Game()
        for san in ["e4", "e5", "Nf3", "Nc6", "Bc4", "Nf6"] { game.play(san: san) }
        var scene = BoardScene(game.position)
        for move in game.position.legalMoves(from: Squares.parse("f3")!) { scene.mark(move.to, move.isCapture ? .capture : .move) }
        let castle = game.position.move(san: "O-O")!
        let moving = (0..<24).map { BoardScene(before: game.position, move: castle, progress: (Double($0) + 0.5) / 24) }
        var close = OrbitCamera()
        close.zoom(by: 2)
        for _ in 0..<600 { close.update(1 / 60) }
        XCTAssertGreaterThan(close.zoom, 1.5)
        for (name, scenes, camera) in [("whole board", [scene], OrbitCamera()), ("piece moving", moving, OrbitCamera()), ("close view", [scene], close)] {
            // The best of three runs, because another program may use the GPU.
            let time = try (0..<3).map { _ in try renderer.sustainedFrameTime(scenes, camera: camera, style: RenderStyle(), frames: 210, width: 2560, height: 1600) }.min()!
            print(String(format: "Sustained at 2560 x 1600, high shadows, %@: %.2f ms per frame, %.0f fps", name, time * 1000, 1 / time))
            XCTAssertGreaterThan(time, 0)
            XCTAssertLessThan(time, 1.0 / 60, name)
        }
    }

    func testHiddenMoveMarkShinesThroughThePiece() throws {
        let renderer = try renderer()
        // From behind a white queen on d1, the mark on d2 is covered.
        let position = Position(fen: "4k3/8/8/8/8/8/8/3QK3 w - - 0 1")!
        var marked = BoardScene(position)
        marked.mark(Squares.parse("d2")!, .move)
        let camera = OrbitCamera(preset: .cinematic)
        let plain = try renderer.image(BoardScene(position), camera: camera, width: 900, height: 600), shown = try renderer.image(marked, camera: camera, width: 900, height: 600)
        XCTAssertNotEqual(plain.dataProvider?.data, shown.dataProvider?.data)
    }

    // MARK: Meshes

    func testPieceMeshesAreWholeAndSized() {
        for mesh in PieceMeshes.all + PieceMeshes.middle + PieceMeshes.light {
            // Every triangle must face outwards, because back faces are not drawn.
            var wrong = 0
            for i in stride(from: 0, to: mesh.indices.count, by: 3) {
                let t = (0..<3).map { mesh.vertices[Int(mesh.indices[i + $0])] }
                func xyz(_ v: SIMD4<Float>) -> SIMD3<Float> { SIMD3(v.x, v.y, v.z) }
                let face = simd_cross(xyz(t[1].position) - xyz(t[0].position), xyz(t[2].position) - xyz(t[0].position))
                if simd_length(face) > 1e-7, simd_dot(simd_normalize(face), xyz(t[0].normal + t[1].normal + t[2].normal)) < -0.6 { wrong += 1 }
            }
            XCTAssertLessThan(Double(wrong), Double(mesh.indices.count / 3) * 0.002)
        }
        for (kind, mesh) in zip(PieceKind.allCases, PieceMeshes.light) { XCTAssertLessThan(Double(mesh.indices.count), (kind == .rook ? 0.6 : 0.34) * Double(PieceMeshes.all[kind.rawValue].indices.count)) }
        for (fine, (middle, light)) in zip(PieceMeshes.all, zip(PieceMeshes.middle, PieceMeshes.light)) {
            XCTAssertLessThan(Double(middle.indices.count), Double(fine.indices.count) * 0.7)
            XCTAssertGreaterThan(middle.indices.count, light.indices.count)
        }
        for kind in PieceKind.allCases {
            let mesh = PieceMeshes.build(kind)
            XCTAssertGreaterThan(mesh.indices.count, 3000, "\(kind)")
            XCTAssertEqual(mesh.indices.count % 3, 0)
            XCTAssertLessThan(Int(mesh.indices.max()!), mesh.vertices.count)
            for vertex in mesh.vertices {
                XCTAssertTrue(vertex.position.x.isFinite && vertex.position.y.isFinite && vertex.position.z.isFinite)
                let n = SIMD3(vertex.normal.x, vertex.normal.y, vertex.normal.z)
                if abs(simd_length(n) - 1) > 0.05 { return XCTFail("\(kind) has a bad normal \(n)") }
            }
            let bounds = mesh.bounds, size = PieceMeshes.size(kind)
            XCTAssertEqual(bounds.low.y, 0, accuracy: 0.03)
            XCTAssertEqual(bounds.high.y, size.height, accuracy: 0.12, "\(kind)")
            XCTAssertLessThan(max(bounds.high.x, -bounds.low.x), 0.48, "\(kind) must fit its square")
        }
    }

    // MARK: Camera and picking

    func testPickingFindsEverySquareFromEveryPreset() {
        let empty = Position(fen: "4k3/8/8/8/8/8/8/4K3 w - - 0 1")!
        for preset in CameraPreset.allCases {
            let camera = OrbitCamera(preset: preset)
            for square in 0..<64 where empty.piece(at: square) == nil {
                guard let point = camera.project(BoardGeometry.centre(square), aspect: 1.5) else { XCTFail("behind the camera"); continue }
                XCTAssertEqual(camera.pick(point, aspect: 1.5, position: empty).board, square, "\(preset) \(Squares.name(square))")
            }
        }
        let camera = OrbitCamera(preset: .white)
        let e1 = Squares.parse("e1")!
        let head = camera.project(BoardGeometry.centre(e1) + SIMD3(0, 1.2, 0), aspect: 1.5)!
        XCTAssertEqual(camera.pick(head, aspect: 1.5, position: empty).piece, e1)
        XCTAssertNil(camera.pick(SIMD2(0.01, 0.01), aspect: 1.5, position: empty).board)
    }

    func testPresetsKeepTheWholeBoardInView() {
        let h = BoardGeometry.half
        for preset in [CameraPreset.white, .black, .overhead, .free] {
            let camera = OrbitCamera(preset: preset)
            for corner in [SIMD3<Float>(-h, 0, -h), SIMD3(h, 0, -h), SIMD3(-h, 0, h), SIMD3(h, 0, h)] {
                let p = camera.project(corner, aspect: 1.34)!
                XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y), "\(preset) cuts a corner at \(p)")
            }
        }
    }

    func testZoomLimitsAndDamping() {
        var camera = OrbitCamera()
        camera.zoom(by: 100)
        let first = camera.zoom
        camera.update(1 / 120)
        XCTAssertGreaterThan(camera.zoom, first)
        XCTAssertLessThan(camera.zoom, 1.5, "Zoom glides, it does not jump")
        for _ in 0..<1200 { camera.update(1 / 120) }
        XCTAssertEqual(camera.zoom, 2.4, accuracy: 0.001)
        camera.zoom(by: 0.0001)
        for _ in 0..<1200 { camera.update(1 / 120) }
        XCTAssertEqual(camera.zoom, 0.6, accuracy: 0.001)
        XCTAssertFalse(camera.isMoving)
        camera.zoom(by: .nan)
        XCTAssertFalse(camera.isMoving)

        // A flick keeps turning, then stops, and the path does not depend on the frame rate.
        var slow = OrbitCamera(), fast = OrbitCamera()
        slow.release(vx: 900, vy: 0)
        fast.release(vx: 900, vy: 0)
        for _ in 0..<30 { slow.update(1 / 60) }
        for _ in 0..<60 { fast.update(1 / 120) }
        XCTAssertNotEqual(slow.yaw, OrbitCamera().yaw)
        XCTAssertEqual(slow.yaw, fast.yaw, accuracy: 0.05)
        for _ in 0..<1200 { slow.update(1 / 60) }
        XCTAssertFalse(slow.isMoving)
        camera.orbit(dx: 0, dy: 100_000)
        for _ in 0..<1200 { camera.update(1 / 60) }
        XCTAssertLessThan(camera.pitch, .pi / 2)
        XCTAssertEqual(camera.preset, .free)
    }

    // MARK: Move animation

    private func piece(_ scene: BoardScene, _ kind: PieceKind, _ side: Side) -> PieceInstance? { scene.pieces.first { $0.piece == Piece(side, kind) } }

    func testKnightLeapsAndCaptureFades() {
        let before = Position(fen: "4k3/8/8/4p3/8/5N2/8/4K3 w - - 0 1")!, move = before.move(uci: "f3e5")!
        let middle = BoardScene(before: before, move: move, progress: 0.5)
        XCTAssertGreaterThan(piece(middle, .knight, .white)!.position.y, 1.2, "A knight clears the pieces between")
        let late = BoardScene(before: before, move: move, progress: 0.9)
        let pawn = piece(late, .pawn, .black)
        XCTAssertTrue(pawn == nil || (pawn!.alpha < 0.6 && pawn!.lean > 0.4))
        let end = BoardScene(before: before, move: move, progress: 1)
        XCTAssertNil(piece(end, .pawn, .black))
        XCTAssertEqual(end, BoardScene(before.making(move)))
        let near = BoardScene(before: before, move: move, progress: 0.999)
        XCTAssertLessThan(simd_distance(piece(near, .knight, .white)!.position, BoardGeometry.centre(move.to)), 0.02)
    }

    func testCastlingMovesBothAndPromotionSwaps() {
        let castle = Position(fen: "4k3/8/8/8/8/8/8/4K2R w K - 0 1")!
        let half = BoardScene(before: castle, move: castle.move(uci: "e1g1")!, progress: 0.6)
        XCTAssertGreaterThan(piece(half, .rook, .white)!.position.y, 1)
        XCTAssertNotEqual(piece(half, .king, .white)!.position.x, BoardGeometry.centre(castle.kingSquare(.white)).x)
        let pawn = Position(fen: "7k/P7/8/8/8/8/8/K7 w - - 0 1")!
        let promote = pawn.move(uci: "a7a8q")!
        XCTAssertNil(piece(BoardScene(before: pawn, move: promote, progress: 0.5), .queen, .white))
        XCTAssertNotNil(piece(BoardScene(before: pawn, move: promote, progress: 0.95), .queen, .white))
        let passing = Position(fen: "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1")!
        let fade = BoardScene(before: passing, move: passing.move(uci: "e5d6")!, progress: 0.8)
        XCTAssertLessThan(piece(fade, .pawn, .black)?.alpha ?? 0, 1)
    }
}
