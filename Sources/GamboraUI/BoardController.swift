import AppKit
import Foundation
import GamboraAudio
import GamboraCore
import GamboraRenderer
import simd

/// Loads the Metal renderer once, away from the main thread, and keeps the piece portraits.
@MainActor
public final class RendererStore: ObservableObject {
    public static let shared = RendererStore()

    @Published public private(set) var renderer: SceneRenderer?
    @Published public private(set) var failure: String?
    private var loading = false
    private var portraits: [String: NSImage] = [:]

    public func load() {
        guard renderer == nil, !loading, failure == nil else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try SceneRenderer() }
            await MainActor.run {
                switch result {
                case .success(let renderer): self.renderer = renderer
                case .failure: self.failure = "This Mac could not start the Metal renderer."
                }
                self.loading = false
            }
        }
    }

    /// For tests and image export, which cannot wait for a later frame.
    public func loadNow() throws { if renderer == nil { renderer = try SceneRenderer() } }

    func portrait(_ piece: Piece, _ set: PieceSet, size: Int = 220) -> NSImage? {
        let key = "\(piece.code)-\(set.rawValue)-\(size)"
        if let image = portraits[key] { return image }
        guard let renderer else { return nil }
        var style = RenderStyle()
        style.pieces = set
        guard let image = try? renderer.portrait(piece, style: style, size: size) else { return nil }
        let result = NSImage(cgImage: image, size: NSSize(width: size / 2, height: size / 2))
        portraits[key] = result
        return result
    }
}

/// What a key does on a board that has the keyboard focus.
public enum BoardKey: Sendable { case left, right, up, down, select, cancel }

/// What one 3D board shows: a position or a move in flight, highlights, the camera and the look.
@MainActor
public final class BoardController: ObservableObject {
    struct Flight {
        let before: Position
        let move: Move
        let start: TimeInterval
        let duration: TimeInterval
    }

    public private(set) var position = Position.start
    private var flight: Flight?
    /// Set by the replay slider: a move and how far it has travelled.
    private var held: (before: Position, move: Move, progress: Double)?

    public var marks: [Square: BoardMark] = [:] { didSet { if marks != oldValue { invalidate() } } }
    public var arc: HintArc? { didSet { if arc != oldValue { invalidate() } } }
    public var arcLabel: String? { didSet { if arcLabel != oldValue { invalidate() } } }
    /// Where the pointer is, and the size of the view it is in.
    var pointer: (point: CGPoint, size: CGSize)? { didSet { if pointer?.point != oldValue?.point { invalidate() } } }
    /// Square chosen with the arrow keys.
    public var cursor: Square? { didSet { if cursor != oldValue { invalidate() } } }
    public var style = RenderStyle() { didSet { if style != oldValue { invalidate() } } }
    public var camera = OrbitCamera()
    @Published public private(set) var preset = CameraPreset.white
    public private(set) var blackAtBottom = false

    /// Called for every drawn frame with the time since the last one. Returns true to keep drawing.
    var onFrame: ((Double) -> Bool)?
    var onClick: ((OrbitCamera.Hit) -> Void)?
    /// What a click on this hit would do. The page decides, and hover shows the same answer.
    var onTarget: ((OrbitCamera.Hit) -> BoardTarget?)?
    /// Returns false for a key the page does not use.
    var onKey: ((BoardKey) -> Bool)?
    /// With Reduce Motion on, pieces and camera change at once. Tests set it.
    public var reducesMotion: Bool?
    var isStill: Bool { reducesMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Wakes the display link of the view that shows this board.
    var wake: (() -> Void)?

    public init() {}

    func invalidate() { wake?() }

    // MARK: Content

    /// Shows a position at once.
    public func show(_ position: Position) {
        self.position = position
        flight = nil
        held = nil
        invalidate()
    }

    /// Plays a move from the shown position. Returns the seconds it takes.
    @discardableResult
    public func animate(_ move: Move, from before: Position) -> TimeInterval {
        guard !isStill else {
            show(before.making(move))
            return 0
        }
        let duration = before.piece(at: move.from).map { BoardScene.duration(move, piece: $0.kind) } ?? 0
        flight = Flight(before: before, move: move, start: ProcessInfo.processInfo.systemUptime, duration: duration)
        held = nil
        position = before.making(move)
        invalidate()
        return duration
    }

    /// Shows a move part of the way along, for scrubbing.
    func hold(before: Position, move: Move?, progress: Double) {
        flight = nil
        held = move.map { (before, $0, isStill ? (progress < 0.5 ? 0 : 1) : progress) }
        position = before
        invalidate()
    }

    /// The scene for this moment, and whether it is still changing.
    func scene(now: TimeInterval) -> (scene: BoardScene, moving: Bool) {
        var scene: BoardScene
        var moving = false
        if let held {
            scene = BoardScene(before: held.before, move: held.move, progress: held.progress)
        } else if let flight {
            let progress = (now - flight.start) / max(flight.duration, 0.001)
            if progress >= 1 {
                self.flight = nil
                scene = BoardScene(position)
            } else {
                scene = BoardScene(before: flight.before, move: flight.move, progress: progress)
                moving = true
            }
        } else {
            scene = BoardScene(position)
        }
        scene.marks = marks
        if let cursor { scene.mark(cursor, .cursor) }
        if let hovered { scene.mark(hovered, .pointer) }
        scene.arc = arc
        return (scene, moving)
    }

    // MARK: Camera

    public func select(_ preset: CameraPreset, animated: Bool = true) {
        camera.select(preset, blackAtBottom: blackAtBottom, animated: animated && !isStill)
        self.preset = preset
        invalidate()
    }

    /// Puts a side at the near edge.
    public func face(_ side: Side, animated: Bool = true) {
        blackAtBottom = side == .black
        switch preset {
        case .white, .black: select(side == .white ? .white : .black, animated: animated)
        default: select(preset, animated: animated)
        }
    }

    public func flip() { face(blackAtBottom ? .white : .black) }

    /// The square next to another one as the player sees the board.
    func next(_ square: Square, _ key: BoardKey) -> Square {
        let turn = blackAtBottom ? -1 : 1
        let file = Squares.file(square) + (key == .right ? turn : key == .left ? -turn : 0)
        let rank = Squares.rank(square) + (key == .up ? turn : key == .down ? -turn : 0)
        return Squares.at(file: min(max(file, 0), 7), rank: min(max(rank, 0), 7))
    }

    /// A square in words for VoiceOver, such as "e4, white pawn, can be captured".
    public func describe(_ square: Square) -> String {
        var parts = [Squares.name(square), position.piece(at: square).map { "\($0.side.name.lowercased()) \($0.kind.name.lowercased())" } ?? "empty"]
        let mark = marks[square] ?? []
        if mark.contains(.selected) { parts.append("selected") }
        if mark.contains(.move) { parts.append("legal move") }
        if mark.contains(.capture) { parts.append("can be captured") }
        if mark.contains(.check) { parts.append("in check") }
        if mark.contains(.hint) { parts.append("hint") }
        if mark.contains(.lastMove) { parts.append("last move") }
        return parts.joined(separator: ", ")
    }

    /// Where a square lies in a view of the given size, with a top-left origin.
    func frame(of square: Square, in size: CGSize) -> CGRect {
        let c = BoardGeometry.centre(square), corners = [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)]
        let points = corners.compactMap { place(c + SIMD3(Float($0.0), 0, Float($0.1)), in: size) }
        guard points.count == 4 else { return .zero }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    func noteFreeOrbit() { if preset != camera.preset { preset = camera.preset } }

    func pick(_ point: CGPoint, in size: CGSize) -> OrbitCamera.Hit {
        guard size.width > 0, size.height > 0 else { return OrbitCamera.Hit() }
        return camera.pick(SIMD2(Float(point.x / size.width), Float(point.y / size.height)), aspect: Float(size.width / size.height), position: position)
    }

    func click(at point: CGPoint, in size: CGSize) { onClick?(pick(point, in: size)) }

    func target(at point: CGPoint, in size: CGSize) -> BoardTarget? { onTarget?(pick(point, in: size)) }

    /// The square that would react to a click right now. It follows the camera and the position, not only the pointer.
    var hovered: Square? { pointer.flatMap { isCovered($0.point) ? nil : target(at: $0.point, in: $0.size)?.square } }

    // MARK: Glass

    /// Panels in front of the board. The renderer blurs the board behind them.
    @Published public private(set) var glass: [GlassPane] = []
    private var glassBefore: [GlassPane] = []
    private var glassStart = -1.0
    static let glassSeconds = 0.16

    /// With animated set, panes grow, shrink and fade in step with the panels.
    public func setGlass(_ panes: [GlassPane], animated: Bool = false) {
        guard panes != glass else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if animated, !isStill {
            glassBefore = glassNow(now).panes
            glassStart = now
        } else if glassStart < 0 || now - glassStart >= BoardController.glassSeconds { glassStart = -1 }
        glass = panes
        invalidate()
    }

    func glassNow(_ now: TimeInterval) -> (panes: [GlassPane], moving: Bool) {
        let time = (now - glassStart) / BoardController.glassSeconds
        guard glassStart >= 0, time < 1 else { return (glass, false) }
        let share = max(0, time) * max(0, time) * (3 - 2 * max(0, time))
        var panes = glassBefore.filter { old in !glass.contains { $0.id == old.id } }.map { old in
            var gone = old
            gone.strength = 0
            return old.mixed(gone, share)
        }
        for pane in glass {
            if let old = glassBefore.first(where: { $0.id == pane.id }) { panes.append(old.mixed(pane, share)) } else {
                var fresh = pane
                fresh.strength = 0
                panes.append(fresh.mixed(pane, share))
            }
        }
        return (panes, true)
    }

    /// True where a panel lies over the board, so the squares behind it do not react.
    func isCovered(_ point: CGPoint) -> Bool { glass.contains { $0.rect.contains(point) } }

    /// Where a square sounds from, as the camera sees it.
    func pan(of square: Square) -> Double { SoundStage.pan(file: Squares.file(square), rank: Squares.rank(square), yaw: Double(camera.yaw)) }

    /// Where a point of the board appears in a view of the given size.
    func place(_ world: SIMD3<Float>, in size: CGSize) -> CGPoint? {
        guard size.height > 0 else { return nil }
        return camera.project(world, aspect: Float(size.width / size.height)).map { CGPoint(x: Double($0.x) * size.width, y: Double($0.y) * size.height) }
    }
}
