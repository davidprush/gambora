import CoreGraphics
import CoreText
import Foundation
import GamboraCore
import Metal
import simd

/// Draws a BoardScene with Metal: a shadow pass, a mirrored pass for reflections, and a 4x MSAA main pass.
public final class SceneRenderer: @unchecked Sendable {
    public enum Failure: Error { case noDevice, noQueue, noTexture }

    public static let samples = 4
    static let colorFormat = MTLPixelFormat.bgra8Unorm_srgb
    static let depthFormat = MTLPixelFormat.depth32Float

    private struct Frame {
        var viewProjection = Mat4(1)
        var mirrorViewProjection = Mat4(1)
        var lightViewProjection = Mat4(1)
        var camera = Vec4()
        var light = Vec4()
        var viewport = Vec4()
        var backdropInner = Vec4()
        var backdropOuter = Vec4()
        var options = Vec4()
        var accents: (Vec4, Vec4, Vec4, Vec4, Vec4, Vec4) = (Vec4(), Vec4(), Vec4(), Vec4(), Vec4(), Vec4())
        var marks: (SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>,
                    SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>, SIMD4<UInt32>)
            = (.init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init(), .init())
    }

    private struct Instance {
        var model: Mat4
        var info: Vec4
        var tint = Vec4(1, 1, 1, 1)
    }

    private struct GPUMesh {
        let vertices: MTLBuffer
        let indices: MTLBuffer
        let count: Int
    }

    private struct Batch {
        let mesh: GPUMesh
        var items: [Instance]
    }

    public let device: MTLDevice
    /// Seconds the GPU spent on the last still picture.
    public private(set) var lastGPUTime = 0.0
    let queue: MTLCommandQueue
    /// Solid pieces need no blending, which lets the GPU skip every hidden fragment.
    private let solidPipeline: MTLRenderPipelineState
    private let mirrorSolidPipeline: MTLRenderPipelineState
    private let clearPipeline: MTLRenderPipelineState
    private let mirrorClearPipeline: MTLRenderPipelineState
    /// Move marks where a piece stands in front of them.
    private let hiddenMarkPipeline: MTLRenderPipelineState
    /// Depth only, drawn before see-through pieces so just their front surface is blended.
    private let pieceDepthPipeline: MTLRenderPipelineState
    private let mirrorDepthPipeline: MTLRenderPipelineState
    private let shadowPipeline: MTLRenderPipelineState
    private let boardPipeline: MTLRenderPipelineState
    private let tablePipeline: MTLRenderPipelineState
    private let backdropPipeline: MTLRenderPipelineState
    private let depthWrite: MTLDepthStencilState
    private let depthRead: MTLDepthStencilState
    /// Passes only behind something.
    private let depthBehind: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private let pieces: [GPUMesh]
    /// For close views. A tall window shows no difference from the fine meshes, which only portraits need.
    private let middlePieces: [GPUMesh]
    /// About a sixth of the triangles, for the whole-board view, the shadows and the reflections.
    private let lightPieces: [GPUMesh]
    private let boardMesh: GPUMesh
    private let dashMesh: GPUMesh
    private let arrowMesh: GPUMesh
    private let glyphs: MTLTexture
    private let blank: MTLTexture

    private let volume: MTLTexture
    private var shadowMap: MTLTexture?
    /// Pieces already drawn into the shadow map. Turning the camera does not move shadows, so the map is kept.
    private var shadowedPieces: [PieceInstance]?
    private var targets: Targets?
    private let glassStage: GlassStage

    private struct Targets {
        let width: Int, height: Int
        let color: MTLTexture, depth: MTLTexture
        let mirror: MTLTexture, mirrorDepth: MTLTexture
    }

    public convenience init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw Failure.noDevice }
        try self.init(device: device)
    }

    public init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw Failure.noQueue }
        self.queue = queue
        glassStage = try GlassStage(device: device)
        let options = MTLCompileOptions()
        let library = try device.makeLibrary(source: Shaders.source, options: options)

        func pipeline(_ vertex: String, _ fragment: String?, samples: Int, color: Bool = true, depth: Bool = true, blend: Bool = false, writes: Bool = true) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
            d.rasterSampleCount = samples
            if depth { d.depthAttachmentPixelFormat = SceneRenderer.depthFormat }
            if color {
                let target = d.colorAttachments[0]!
                target.pixelFormat = SceneRenderer.colorFormat
                if !writes { target.writeMask = [] }
                if blend {
                    target.isBlendingEnabled = true
                    target.sourceRGBBlendFactor = .one
                    target.destinationRGBBlendFactor = .oneMinusSourceAlpha
                    target.sourceAlphaBlendFactor = .one
                    target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        solidPipeline = try pipeline("pieceVertex", "pieceFragment", samples: SceneRenderer.samples)
        mirrorSolidPipeline = try pipeline("pieceVertex", "pieceFragment", samples: 1)
        clearPipeline = try pipeline("pieceVertex", "pieceFragment", samples: SceneRenderer.samples, blend: true)
        mirrorClearPipeline = try pipeline("pieceVertex", "pieceFragment", samples: 1, blend: true)
        pieceDepthPipeline = try pipeline("pieceVertex", nil, samples: SceneRenderer.samples, writes: false)
        mirrorDepthPipeline = try pipeline("pieceVertex", nil, samples: 1, writes: false)
        hiddenMarkPipeline = try pipeline("hiddenMarkVertex", "hiddenMarkFragment", samples: SceneRenderer.samples, blend: true)
        shadowPipeline = try pipeline("shadowVertex", nil, samples: 1, color: false)
        boardPipeline = try pipeline("boardVertex", "boardFragment", samples: SceneRenderer.samples)
        tablePipeline = try pipeline("tableVertex", "tableFragment", samples: SceneRenderer.samples, blend: true)
        backdropPipeline = try pipeline("backdropVertex", "backdropFragment", samples: SceneRenderer.samples)

        func depthState(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            guard let state = device.makeDepthStencilState(descriptor: d) else { throw Failure.noQueue }
            return state
        }
        depthWrite = try depthState(.lessEqual, write: true)
        depthRead = try depthState(.less, write: false)
        depthBehind = try depthState(.greater, write: false)
        depthOff = try depthState(.always, write: false)

        func upload(_ mesh: MeshData) throws -> GPUMesh {
            guard let v = device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<MeshVertex>.stride),
                  let i = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * 4) else { throw Failure.noTexture }
            return GPUMesh(vertices: v, indices: i, count: mesh.indices.count)
        }
        pieces = try PieceMeshes.all.map(upload)
        middlePieces = try PieceMeshes.middle.map(upload)
        lightPieces = try PieceMeshes.light.map(upload)
        volume = try SceneRenderer.makeVolume(device)
        boardMesh = try upload(PieceMeshes.board(half: BoardGeometry.half, thickness: BoardGeometry.thickness))
        dashMesh = try upload(PieceMeshes.dash())
        arrowMesh = try upload(PieceMeshes.arrow())
        glyphs = try SceneRenderer.makeGlyphs(device, queue)
        blank = try SceneRenderer.texture(device, SceneRenderer.colorFormat, 1, 1, usage: [.shaderRead], storage: .shared)
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt32(0)], bytesPerRow: 4)
    }

    private static func texture(_ device: MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int, samples: Int = 1,
                                usage: MTLTextureUsage, storage: MTLStorageMode = .private) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.usage = usage
        d.storageMode = storage
        if samples > 1 {
            d.textureType = .type2DMultisample
            d.sampleCount = samples
        }
        guard let texture = device.makeTexture(descriptor: d) else { throw Failure.noTexture }
        return texture
    }

    /// The sixteen board letters in one strip: a to h, then 1 to 8.
    /// Repeating volume of random values behind the wood grain, stone veins and ivory.
    private static func makeVolume(_ device: MTLDevice) throws -> MTLTexture {
        let side = 64, d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .r16Unorm
        d.width = side
        d.height = side
        d.depth = side
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d) else { throw Failure.noTexture }
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let values = (0..<side * side * side).map { _ -> UInt16 in
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return UInt16(truncatingIfNeeded: state >> 32)
        }
        texture.replace(region: MTLRegionMake3D(0, 0, 0, side, side, side), mipmapLevel: 0, slice: 0, withBytes: values, bytesPerRow: side * 2, bytesPerImage: side * side * 2)
        return texture
    }

    private static func makeGlyphs(_ device: MTLDevice, _ queue: MTLCommandQueue) throws -> MTLTexture {
        let cell = 128, width = cell * 16
        var pixels = [UInt8](repeating: 0, count: width * cell)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: cell, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 88, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 88, nil)
            for (i, letter) in ["a", "b", "c", "d", "e", "f", "g", "h", "1", "2", "3", "4", "5", "6", "7", "8"].enumerated() {
                let text = NSAttributedString(string: letter, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
                ])
                let line = CTLineCreateWithAttributedString(text)
                let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
                context.textPosition = CGPoint(x: Double(i * cell) + (Double(cell) - advance) / 2, y: 34)
                CTLineDraw(line, context)
            }
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: cell, mipmapped: true)
        d.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: d), let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else {
            throw Failure.noTexture
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, cell), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        buffer.commit()
        return texture
    }

    private func prepare(width: Int, height: Int, shadow: Int) throws -> Targets {
        if shadowMap?.width != shadow {
            shadowedPieces = nil
            shadowMap = try SceneRenderer.texture(device, .depth32Float, shadow, shadow, usage: [.renderTarget, .shaderRead])
        }
        if let targets, targets.width == width, targets.height == height { return targets }
        let mw = max(1, width / 2), mh = max(1, height / 2)
        let made = Targets(
            width: width, height: height,
            color: try SceneRenderer.texture(device, SceneRenderer.colorFormat, width, height, samples: SceneRenderer.samples, usage: .renderTarget, storage: .memoryless),
            depth: try SceneRenderer.texture(device, SceneRenderer.depthFormat, width, height, samples: SceneRenderer.samples, usage: .renderTarget, storage: .memoryless),
            mirror: try SceneRenderer.texture(device, SceneRenderer.colorFormat, mw, mh, usage: [.renderTarget, .shaderRead]),
            mirrorDepth: try SceneRenderer.texture(device, SceneRenderer.depthFormat, mw, mh, usage: .renderTarget, storage: .memoryless))
        targets = made
        return made
    }

    // MARK: Scene to instances

    private static func model(_ item: PieceInstance) -> Mat4 {
        var m = Mat4.translation(item.position)
        if item.lean != 0, simd_length(item.leanDirection) > 0 {
            m = m * Mat4.rotation(item.lean, axis: Vec3(item.leanDirection.y, 0, -item.leanDirection.x))
        }
        if item.piece.kind == .knight {
            // Knights look across the board towards the enemy, turned enough to show their profile.
            m = m * Mat4.rotation(item.piece.side == .white ? 0.62 : .pi + 0.62, axis: Vec3(0, 1, 0))
        } else if item.piece.kind == .bishop {
            m = m * Mat4.rotation(item.piece.side == .white ? -0.95 : .pi - 0.95, axis: Vec3(0, 1, 0))
        }
        return m * Mat4.scale(Vec3(repeating: item.scale))
    }

    private func batches(_ scene: BoardScene, style: RenderStyle, meshes: [GPUMesh]) -> (solid: [Batch], clear: [Batch], markers: [Batch]) {
        var solid = [Batch](), clear = [Batch](), markers = [Batch]()
        for kind in PieceKind.allCases {
            var opaque = [Instance](), faded = [Instance]()
            for (index, item) in scene.pieces.enumerated() where item.piece.kind == kind {
                let m = style.pieces.materials(white: item.piece.side == .white)
                let instance = Instance(model: SceneRenderer.model(item), info: Vec4(m.body, m.accent, item.alpha, Float(index % 7)))
                if item.alpha < 1 || style.pieces == .crystal { faded.append(instance) } else { opaque.append(instance) }
            }
            if !opaque.isEmpty { solid.append(Batch(mesh: meshes[kind.rawValue], items: opaque)) }
            if !faded.isEmpty { clear.append(Batch(mesh: meshes[kind.rawValue], items: faded)) }
        }
        if let arc = scene.arc {
            let gold = Vec4(1.0, 0.70, 0.20, 1)
            func along(_ a: Vec3, _ b: Vec3, _ radius: Float) -> Mat4 {
                let d = b - a, length = simd_length(d)
                let turn = Mat4(simd_quatf(from: Vec3(0, 1, 0), to: d / length))
                return Mat4.translation(a) * turn * Mat4.scale(Vec3(radius, length, radius))
            }
            let distance = simd_distance(BoardGeometry.centre(arc.from), BoardGeometry.centre(arc.to))
            let dashes = max(9, Int(distance * 1.6) + 9)
            var items = [Instance]()
            let end: Float = 0.90
            for i in 0..<dashes {
                let a = Float(i) / Float(dashes) * end + 0.02, b = a + end / Float(dashes) * 0.60
                items.append(Instance(model: along(BoardGeometry.arcPoint(arc, a), BoardGeometry.arcPoint(arc, b), 0.036), info: Vec4(20, 20, 1, 0), tint: gold))
            }
            markers.append(Batch(mesh: dashMesh, items: items))
            let tip = along(BoardGeometry.arcPoint(arc, 0.905), BoardGeometry.arcPoint(arc, 0.99), 0.115)
            markers.append(Batch(mesh: arrowMesh, items: [Instance(model: tip, info: Vec4(20, 20, 1, 0), tint: gold)]))
        }
        return (solid, clear, markers)
    }

    private func draw(_ batches: [Batch], _ encoder: MTLRenderCommandEncoder) {
        for batch in batches {
            // setVertexBytes takes up to 4 KB, which holds 42 instances.
            var start = 0
            while start < batch.items.count {
                let slice = Array(batch.items[start..<min(start + 40, batch.items.count)])
                encoder.setVertexBuffer(batch.mesh.vertices, offset: 0, index: 0)
                encoder.setVertexBytes(slice, length: MemoryLayout<Instance>.stride * slice.count, index: 2)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: batch.mesh.count, indexType: .uint32, indexBuffer: batch.mesh.indices,
                                              indexBufferOffset: 0, instanceCount: slice.count)
                start += slice.count
            }
        }
    }

    // MARK: Encoding

    /// Draws into the given texture, which must use the renderer's colour format. Glass is measured in points, with scale pixels to a point.
    func encode(_ scene: BoardScene, camera: OrbitCamera, style: RenderStyle, blackAtBottom: Bool, into output: MTLTexture,
                buffer: MTLCommandBuffer, bare: Bool = false, glass: [GlassPane] = [], scale: Double = 2) throws {
        guard glass.isEmpty else {
            let canvas = try glassStage.canvas(width: output.width, height: output.height)
            try encode(scene, camera: camera, style: style, blackAtBottom: blackAtBottom, into: canvas, buffer: buffer, bare: bare)
            return try glassStage.encode(glass, scale: scale, into: output, buffer: buffer)
        }
        let width = output.width, height = output.height
        let targets = try prepare(width: width, height: height, shadow: style.shadows.mapSize)
        let aspect = Float(width) / Float(height)
        let view = camera.viewProjection(aspect: aspect)
        let toLight = simd_normalize(Vec3(-0.52, 1.0, 0.40))
        let lightView = Mat4.look(from: toLight * 14, to: Vec3(0, 0.3, 0), up: Vec3(0, 0, -1))

        var frame = Frame()
        frame.viewProjection = view
        frame.mirrorViewProjection = view * Mat4.scale(Vec3(1, -1, 1))
        frame.lightViewProjection = Mat4.orthographic(halfWidth: 6.9, halfHeight: 6.9, near: 4, far: 24) * lightView
        frame.camera = Vec4(camera.eye(aspect: aspect), 0)
        frame.light = Vec4(toLight, style.shadows.taps)
        frame.viewport = Vec4(Float(width), Float(height), style.reflections ? 1 : 0, style.board.index)
        frame.backdropInner = style.backdropInner
        frame.backdropOuter = style.backdropOuter
        frame.options = Vec4(style.showsCoordinates ? 1 : 0, blackAtBottom ? 1 : 0, Float(style.shadows.mapSize), 0.35 + style.glow * 0.65)
        withUnsafeMutableBytes(of: &frame.accents) { $0.copyBytes(from: style.accents.withUnsafeBytes { Array($0) }) }
        withUnsafeMutableBytes(of: &frame.marks) { bytes in
            let words = bytes.bindMemory(to: UInt32.self)
            for (square, mark) in scene.marks where (0..<64).contains(square) { words[square] = mark.rawValue }
            // Pieces at rest darken the board around their foot.
            for item in scene.pieces where item.position.y == 0 && item.lean == 0 && item.alpha == 1 {
                if let square = BoardGeometry.square(at: SIMD2(item.position.x, item.position.z)), simd_distance(item.position, BoardGeometry.centre(square)) < 0.01 { words[square] |= 256 }
            }
        }
        let light = batches(scene, style: style, meshes: lightPieces)
        let batches = bare ? batches(scene, style: style, meshes: pieces) : camera.zoom > 1.5 ? batches(scene, style: style, meshes: middlePieces) : light

        // Shadow map.
        let shadowPass = MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture = shadowMap
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.storeAction = .store
        shadowPass.depthAttachment.clearDepth = 1
        if shadowedPieces != scene.pieces, let encoder = buffer.makeRenderCommandEncoder(descriptor: shadowPass) {
            shadowedPieces = scene.pieces
            encoder.setRenderPipelineState(shadowPipeline)
            encoder.setDepthStencilState(depthWrite)
            encoder.setDepthBias(0.6, slopeScale: 1.6, clamp: 0.01)
            encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            draw(light.solid + light.clear, encoder)
            encoder.endEncoding()
        }

        // Pieces mirrored in the board.
        if style.reflections, !bare {
            let mirrorPass = MTLRenderPassDescriptor()
            mirrorPass.colorAttachments[0].texture = targets.mirror
            mirrorPass.colorAttachments[0].loadAction = .clear
            mirrorPass.colorAttachments[0].storeAction = .store
            mirrorPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            mirrorPass.depthAttachment.texture = targets.mirrorDepth
            mirrorPass.depthAttachment.loadAction = .clear
            mirrorPass.depthAttachment.storeAction = .dontCare
            mirrorPass.depthAttachment.clearDepth = 1
            if let encoder = buffer.makeRenderCommandEncoder(descriptor: mirrorPass) {
                encodePieces(encoder, &frame, mirrorSolidPipeline, light.solid + light.markers, mirrored: 1)
                if !light.clear.isEmpty {
                    encodePieces(encoder, &frame, mirrorDepthPipeline, light.clear, mirrored: 1)
                    encodePieces(encoder, &frame, mirrorClearPipeline, light.clear, mirrored: 1)
                }
                encoder.endEncoding()
            }
        }

        let main = MTLRenderPassDescriptor()
        main.colorAttachments[0].texture = targets.color
        main.colorAttachments[0].resolveTexture = output
        main.colorAttachments[0].loadAction = .clear
        main.colorAttachments[0].storeAction = .multisampleResolve
        main.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        main.depthAttachment.texture = targets.depth
        main.depthAttachment.loadAction = .clear
        main.depthAttachment.storeAction = .dontCare
        main.depthAttachment.clearDepth = 1
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: main) else { throw Failure.noTexture }
        if !bare {
            encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            encoder.setRenderPipelineState(backdropPipeline)
            encoder.setDepthStencilState(depthOff)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.setRenderPipelineState(tablePipeline)
            encoder.setDepthStencilState(depthRead)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.setRenderPipelineState(boardPipeline)
            encoder.setDepthStencilState(depthWrite)
            encoder.setFragmentTexture(shadowMap, index: 0)
            encoder.setFragmentTexture(style.reflections ? targets.mirror : blank, index: 1)
            encoder.setFragmentTexture(glyphs, index: 2)
            encoder.setFragmentTexture(volume, index: 4)
            encoder.setVertexBuffer(boardMesh.vertices, offset: 0, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: boardMesh.count, indexType: .uint32, indexBuffer: boardMesh.indices, indexBufferOffset: 0)
        }
        encodePieces(encoder, &frame, solidPipeline, batches.solid + batches.markers, mirrored: 0)
        if !batches.clear.isEmpty {
            encodePieces(encoder, &frame, pieceDepthPipeline, batches.clear, mirrored: 0)
            encodePieces(encoder, &frame, clearPipeline, batches.clear, mirrored: 0)
        }
        // A move mark that a piece hides shines through it faintly.
        let hidden = scene.marks.filter { !$0.value.isDisjoint(with: [.move, .capture]) }.sorted { $0.key < $1.key }.map { square, mark in
            Vec4(BoardGeometry.centre(square), mark.contains(.capture) ? 1 : 0)
        }
        if !bare, !hidden.isEmpty {
            encoder.setRenderPipelineState(hiddenMarkPipeline)
            encoder.setDepthStencilState(depthBehind)
            encoder.setCullMode(.none)
            encoder.setVertexBytes(hidden, length: MemoryLayout<Vec4>.stride * hidden.count, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: hidden.count)
        }
        encoder.endEncoding()
    }

    private func encodePieces(_ encoder: MTLRenderCommandEncoder, _ frame: inout Frame, _ pipeline: MTLRenderPipelineState, _ batches: [Batch], mirrored: UInt32) {
        var flag = mirrored
        encoder.setFrontFacing(mirrored == 1 ? .clockwise : .counterClockwise)
        encoder.setCullMode(.back)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthWrite)
        encoder.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
        encoder.setVertexBytes(&flag, length: 4, index: 3)
        encoder.setFragmentBytes(&flag, length: 4, index: 3)
        encoder.setFragmentTexture(shadowMap, index: 0)
        encoder.setFragmentTexture(volume, index: 4)
        draw(batches, encoder)
    }

    /// Draws many frames the way the window does, with up to three under way at once and the camera turning, and returns the seconds per frame.
    /// This is what the display sees over time, including the overlap between frames.
    func sustainedFrameTime(_ scenes: [BoardScene], camera: OrbitCamera, style: RenderStyle, frames: Int, width: Int, height: Int, glass: [GlassPane] = []) throws -> Double {
        let outputs = try (0..<3).map { _ in try SceneRenderer.texture(device, SceneRenderer.colorFormat, width, height, usage: .renderTarget) }
        let gate = DispatchSemaphore(value: 3)
        var camera = camera, first: MTLCommandBuffer?, last: MTLCommandBuffer?
        for index in 0..<frames {
            gate.wait()
            camera.orbit(dx: index % 60 < 30 ? 3 : -3, dy: 0)
            camera.update(1.0 / 120)
            guard let buffer = queue.makeCommandBuffer() else { throw Failure.noQueue }
            buffer.addCompletedHandler { _ in gate.signal() }
            try encode(scenes[index % scenes.count], camera: camera, style: style, blackAtBottom: false, into: outputs[index % 3], buffer: buffer, glass: glass)
            buffer.commit()
            // The first frames fill caches and wake the GPU, so counting starts later.
            if index == 29 { first = buffer }
            last = buffer
        }
        last?.waitUntilCompleted()
        guard let first, let last, frames > 30 else { return 0 }
        return (last.gpuEndTime - first.gpuEndTime) / Double(frames - 30)
    }

    private var benchTexture: MTLTexture?
    public func benchmarkFrame(_ scene: BoardScene, camera: OrbitCamera, style: RenderStyle = RenderStyle(), blackAtBottom: Bool = false,
                               width: Int, height: Int, glass: [GlassPane] = []) throws -> (gpuMs: Double, wallMs: Double) {
        if benchTexture?.width != width || benchTexture?.height != height {
            benchTexture = try SceneRenderer.texture(device, SceneRenderer.colorFormat, width, height, usage: [.renderTarget, .shaderRead], storage: .private)
        }
        guard let output = benchTexture, let buffer = queue.makeCommandBuffer() else { throw Failure.noQueue }
        let t0 = CFAbsoluteTimeGetCurrent()
        try encode(scene, camera: camera, style: style, blackAtBottom: blackAtBottom, into: output, buffer: buffer, bare: false, glass: glass)
        buffer.commit()
        buffer.waitUntilCompleted()
        let wallMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        if let error = buffer.error { throw error }
        let gpuMs = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000.0
        lastGPUTime = buffer.gpuEndTime - buffer.gpuStartTime
        return (gpuMs, wallMs)
    }

    // MARK: Images

    /// Draws one still picture. With bare set, only the pieces appear, on a transparent ground.
    public func image(_ scene: BoardScene, camera: OrbitCamera, style: RenderStyle = RenderStyle(), blackAtBottom: Bool = false,
                      width: Int, height: Int, bare: Bool = false, glass: [GlassPane] = []) throws -> CGImage {
        let output = try SceneRenderer.texture(device, SceneRenderer.colorFormat, width, height, usage: [.renderTarget, .shaderRead], storage: .shared)
        guard let buffer = queue.makeCommandBuffer() else { throw Failure.noQueue }
        try encode(scene, camera: camera, style: style, blackAtBottom: blackAtBottom, into: output, buffer: buffer, bare: bare, glass: glass)
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        lastGPUTime = buffer.gpuEndTime - buffer.gpuStartTime
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        output.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | (bare ? CGImageAlphaInfo.premultipliedFirst : .noneSkipFirst).rawValue
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw Failure.noTexture
        }
        return image
    }

    /// Portrait of one piece for the promotion picker, captured pieces and the app icon.
    public func portrait(_ piece: Piece, style: RenderStyle, size: Int, fills: Bool = false) throws -> CGImage {
        var scene = BoardScene()
        scene.pieces = [PieceInstance(piece: piece, position: SIMD3(0, 0, 0))]
        let height = PieceMeshes.size(piece.kind).height
        var camera = OrbitCamera(preset: .white)
        // Side by side, a rook should still look smaller than a queen.
        camera.frame(height: height, span: fills ? height : (height + 1.7) / 2, yaw: piece.side == .white ? 0.12 : .pi + 0.12)
        return try image(scene, camera: camera, style: style, width: size, height: size, bare: true)
    }
}

extension OrbitCamera {
    /// Close view of a single piece at the centre of the board.
    mutating func frame(height: Float, span: Float, yaw: Float) {
        current = Pose(yaw: yaw, pitch: 0.24, zoom: OrbitCamera.baseDistance * 1.42 / (span * 2.35), height: height * 0.50)
        goal = current
    }
}
