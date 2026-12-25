import AppKit
import Foundation
import GamboraCore
import MetalKit

/// Supplies each frame of a live board.
@MainActor
public protocol BoardMetalViewSource: AnyObject {
    /// Advances by the given seconds and returns what to draw. Drawing stops when moving is false.
    func nextFrame(_ seconds: Double, size: CGSize) -> (scene: BoardScene, camera: OrbitCamera, style: RenderStyle, blackAtBottom: Bool, moving: Bool)
    func clicked(at point: CGPoint, size: CGSize)
    func hovered(at point: CGPoint?, size: CGSize)
    func orbit(dx: CGFloat, dy: CGFloat)
    func release(vx: CGFloat, vy: CGFloat)
    func zoom(by factor: CGFloat)
}

/// Live Metal view at the full backing resolution. It follows ProMotion displays up to 120 Hz and sleeps when nothing moves.
public final class BoardMetalView: MTKView, MTKViewDelegate {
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
        setAccessibilityRole(.image)
        setAccessibilityLabel("3D chess board")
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

    public func draw(in view: MTKView) {
        guard let source, drawableSize.width >= 2, drawableSize.height >= 2 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = lastFrame == 0 ? 0 : min(now - lastFrame, 0.1)
        lastFrame = now
        let frame = source.nextFrame(seconds, size: bounds.size)
        guard inFlight.wait(timeout: .now() + 0.05) == .success else { return }
        guard let drawable = currentDrawable, let buffer = renderer.queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        let gate = inFlight
        buffer.addCompletedHandler { _ in gate.signal() }
        do {
            try renderer.encode(frame.scene, camera: frame.camera, style: frame.style, blackAtBottom: frame.blackAtBottom, into: drawable.texture, buffer: buffer)
            buffer.present(drawable)
        } catch {
            NSLog("Gambora could not draw a frame: %@", String(describing: error))
        }
        buffer.commit()
        if !frame.moving { isPaused = true }
    }

    // MARK: Input

    override public var acceptsFirstResponder: Bool { true }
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
        if dragged { endDrag(event) } else { source?.clicked(at: point(event), size: bounds.size) }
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
