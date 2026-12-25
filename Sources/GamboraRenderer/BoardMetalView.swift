import AppKit
import Foundation
import GamboraCore
import MetalKit

/// Supplies each frame of a live board.
@MainActor
public protocol BoardMetalViewSource: AnyObject {
    /// Advances by the given seconds and returns what to draw. Drawing stops when moving is false.
    func nextFrame(_ seconds: Double, size: CGSize) -> (scene: BoardScene, camera: OrbitCamera, style: RenderStyle, blackAtBottom: Bool, moving: Bool)
    /// Glass in front of the board at this moment, and whether it is still changing.
    func glass() -> (panes: [GlassPane], moving: Bool)
    func clicked(at point: CGPoint, size: CGSize)
    func hovered(at point: CGPoint?, size: CGSize)
    func orbit(dx: CGFloat, dy: CGFloat)
    func release(vx: CGFloat, vy: CGFloat)
    func zoom(by factor: CGFloat)
    /// Returns false for a key that is not used.
    func pressed(_ key: BoardMetalView.Key) -> Bool
    /// One square in words, its place in the view with a top-left origin, and the action a click on it has.
    func describe(_ square: Square) -> String
    func frame(of square: Square, size: CGSize) -> CGRect
    func activate(_ square: Square)
}

/// One board square for VoiceOver.
private final class SquareElement: NSAccessibilityElement {
    let square: Square
    weak var board: BoardMetalView?

    init(_ square: Square, _ board: BoardMetalView) {
        self.square = square
        self.board = board
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityParent(board)
    }

    // VoiceOver calls these on the main thread.
    override func accessibilityLabel() -> String? { MainActor.assumeIsolated { board?.source?.describe(square) } }

    override func accessibilityFrame() -> NSRect {
        MainActor.assumeIsolated {
            guard let board, let window = board.window, let area = board.source?.frame(of: square, size: board.bounds.size) else { return .zero }
            let local = NSRect(x: area.minX, y: board.isFlipped ? area.minY : board.bounds.height - area.maxY, width: area.width, height: area.height)
            return window.convertToScreen(board.convert(local, to: nil))
        }
    }

    override func accessibilityPerformPress() -> Bool {
        MainActor.assumeIsolated {
            board?.source?.activate(square)
            board?.wake()
            return board?.source != nil
        }
    }
}

/// Live Metal view at the full backing resolution. It follows ProMotion displays up to 120 Hz and sleeps when nothing moves.
public final class BoardMetalView: MTKView, MTKViewDelegate {
    public enum Key: Sendable { case left, right, up, down, select, cancel }

    private let renderer: SceneRenderer
    public weak var source: BoardMetalViewSource?
    private var lastFrame: TimeInterval = 0
    private var dragged = false
    private var velocity = CGVector.zero
    private var lastDrag: TimeInterval = 0
    private let inFlight = DispatchSemaphore(value: 3)

    public init(renderer: SceneRenderer) {
        self.renderer = renderer
        super.init(frame: .zero, device: renderer.device)
        colorPixelFormat = SceneRenderer.colorFormat
        depthStencilPixelFormat = .invalid
        sampleCount = 1
        framebufferOnly = true
        autoResizeDrawable = true
        preferredFramesPerSecond = 120
        enableSetNeedsDisplay = false
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        delegate = self
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Chess board")
        setAccessibilityHelp("Arrow keys move over the squares. Return or Space picks a piece and plays a move.")
        // Read from the eighth rank down, a to h, like a printed diagram.
        setAccessibilityChildren((0..<64).map { SquareElement(Squares.at(file: $0 % 8, rank: 7 - $0 / 8), self) })
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") }

    /// Starts drawing again after something changed.
    public func wake() {
        if isPaused {
            lastFrame = 0
            isPaused = false
        }
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { wake() }

    /// Size of the last frame, in pixels.
    private var drawnSize = CGSize.zero

    /// A new size is drawn at once, in the same screen update as the layout, so the old frame is never stretched or left blank.
    override public func layout() {
        super.layout()
        guard window != nil, source != nil, drawnSize != .zero, drawableSize != drawnSize, drawableSize == convertToBacking(bounds.size) else { return }
        presentsWithTransaction = true
        draw()
        presentsWithTransaction = false
    }

    public func draw(in view: MTKView) {
        guard let source, drawableSize.width >= 2, drawableSize.height >= 2 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = lastFrame == 0 ? 0 : min(now - lastFrame, 0.1)
        lastFrame = now
        let frame = source.nextFrame(seconds, size: bounds.size), glass = source.glass()
        drawnSize = drawableSize
        guard inFlight.wait(timeout: .now() + 0.05) == .success else { return }
        guard let drawable = currentDrawable, let buffer = renderer.queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        let gate = inFlight
        buffer.addCompletedHandler { _ in gate.signal() }
        do {
            try renderer.encode(frame.scene, camera: frame.camera, style: frame.style, blackAtBottom: frame.blackAtBottom, into: drawable.texture, buffer: buffer,
                                glass: glass.panes, scale: bounds.width > 0 ? drawableSize.width / bounds.width : 2)
            if !presentsWithTransaction { buffer.present(drawable) }
        } catch {
            NSLog("Gambora could not draw a frame: %@", String(describing: error))
        }
        buffer.commit()
        if presentsWithTransaction {
            buffer.waitUntilScheduled()
            drawable.present()
        }
        if !frame.moving, !glass.moving { isPaused = true }
    }

    // MARK: Input

    override public var acceptsFirstResponder: Bool { true }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The board takes the keyboard when its page opens, unless something is being typed.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !(window.firstResponder is NSText) else { return }
            window.makeFirstResponder(self)
        }
    }

    override public func keyDown(with event: NSEvent) {
        let key: Key? = switch event.keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        case 36, 49, 76: .select
        case 53: .cancel
        default: nil
        }
        if let key, event.modifierFlags.intersection([.command, .option, .control]).isEmpty, source?.pressed(key) == true { wake() } else { super.keyDown(with: event) }
    }

    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override public var mouseDownCanMoveWindow: Bool { false }

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override public func mouseMoved(with event: NSEvent) { source?.hovered(at: point(event), size: bounds.size) }
    override public func mouseExited(with event: NSEvent) { source?.hovered(at: nil, size: bounds.size) }

    override public func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        beginDrag()
    }

    override public func rightMouseDown(with event: NSEvent) { beginDrag() }
    override public func mouseDragged(with event: NSEvent) { drag(event) }
    override public func rightMouseDragged(with event: NSEvent) { drag(event) }

    private var travel: CGFloat = 0

    private func beginDrag() {
        dragged = false
        travel = 0
        velocity = .zero
    }

    private func drag(_ event: NSEvent) {
        travel += abs(event.deltaX) + abs(event.deltaY)
        // A few points of slack keep a click from turning the board.
        guard dragged || travel > 4 else { return }
        dragged = true
        let elapsed = max(event.timestamp - lastDrag, 0.004)
        lastDrag = event.timestamp
        velocity = CGVector(dx: velocity.dx * 0.6 + event.deltaX / elapsed * 0.4, dy: velocity.dy * 0.6 + event.deltaY / elapsed * 0.4)
        source?.orbit(dx: event.deltaX, dy: event.deltaY)
        wake()
    }

    override public func mouseUp(with event: NSEvent) {
        // The second half of a double-click is ignored. It would play a move when a legal square lies behind the piece just picked.
        if dragged { endDrag(event) } else if event.clickCount < 2 { source?.clicked(at: point(event), size: bounds.size) }
        wake()
    }

    override public func rightMouseUp(with event: NSEvent) { if dragged { endDrag(event) } }

    private func endDrag(_ event: NSEvent) {
        if event.timestamp - lastDrag < 0.06 { source?.release(vx: velocity.dx, vy: velocity.dy) }
        dragged = false
        wake()
    }

    /// Two fingers on a trackpad turn the board. A mouse wheel, or Option with two fingers, zooms.
    override public func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.option) {
            // The camera already glides, so the system's own momentum events are skipped.
            if event.momentumPhase == [] { source?.orbit(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY) }
        } else {
            let unit: CGFloat = event.hasPreciseScrollingDeltas ? 0.004 : 0.06
            source?.zoom(by: exp(event.scrollingDeltaY * unit))
        }
        wake()
    }

    override public func magnify(with event: NSEvent) {
        source?.zoom(by: 1 + event.magnification)
        wake()
    }
}
