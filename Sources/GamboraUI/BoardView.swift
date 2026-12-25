import AppKit
import GamboraCore
import GamboraRenderer
import SwiftUI

/// The 3D board with its floating label. Shows a live Metal view, or one still picture when stillBoard is set.
struct BoardView: View {
    @ObservedObject var controller: BoardController
    @ObservedObject private var store = RendererStore.shared
    let preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.stillBoard) private var still
    @Environment(\.palette) private var palette

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let renderer = store.renderer {
                    if still {
                        StillBoard(renderer: renderer, controller: controller, style: preferences.style(isLight: scheme == .light), glass: controller.glass, size: geometry.size)
                    } else {
                        LiveBoard(renderer: renderer, controller: controller, style: preferences.style(isLight: scheme == .light), preferences: preferences)
                    }
                } else if let failure = store.failure {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(palette.secondary)
                } else {
                    ProgressView("Setting up the board").controlSize(.small).foregroundStyle(palette.secondary)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(palette.inset)
        .onAppear { store.load() }
    }
}

private struct StillBoard: View {
    let renderer: SceneRenderer
    let controller: BoardController
    let style: RenderStyle
    let glass: [GlassPane]
    let size: CGSize

    var body: some View {
        let (scene, _) = controller.scene(now: ProcessInfo.processInfo.systemUptime)
        ZStack {
            if size.width > 1, size.height > 1,
               let image = try? renderer.image(scene, camera: controller.camera, style: style, blackAtBottom: controller.blackAtBottom,
                                               width: Int(size.width * 2), height: Int(size.height * 2), glass: glass) {
                Image(decorative: image, scale: 2)
            }
            if let arc = controller.arc, let text = controller.arcLabel, let at = controller.place(BoardGeometry.arcTop(arc), in: size) {
                Text(text).font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0xFFE2A0))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color(hex: 0x1A1408), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color(hex: 0xF3C766)))
                    .position(at)
            }
        }
    }
}

private struct LiveBoard: NSViewRepresentable {
    let renderer: SceneRenderer
    let controller: BoardController
    let style: RenderStyle
    let preferences: Preferences

    func makeCoordinator() -> Coordinator { Coordinator(controller) }

    func makeNSView(context: Context) -> BoardMetalView {
        let view = BoardMetalView(renderer: renderer)
        view.source = context.coordinator
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ view: BoardMetalView, context: Context) {
        context.coordinator.attach(view)
        controller.style = style
        controller.camera.orbitInertia = controller.isStill ? 0 : Float(preferences.orbitInertia)
        controller.camera.zoomInertia = controller.isStill ? 0 : Float(preferences.zoomInertia)
        view.preferredFramesPerSecond = preferences.proMotion ? 120 : 60
        view.wake()
    }

    @MainActor
    final class Coordinator: NSObject, BoardMetalViewSource {
        let controller: BoardController
        private weak var view: BoardMetalView?
        private let label = NSTextField(labelWithString: "")
        private let badge = NSView()

        init(_ controller: BoardController) {
            self.controller = controller
            super.init()
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.08, blue: 0.03, alpha: 0.95).cgColor
            badge.layer?.borderColor = NSColor(srgbRed: 0.95, green: 0.78, blue: 0.40, alpha: 1).cgColor
            badge.layer?.borderWidth = 1
            badge.layer?.cornerRadius = 12
            label.font = .systemFont(ofSize: 12, weight: .bold)
            label.textColor = NSColor(srgbRed: 1, green: 0.886, blue: 0.627, alpha: 1)
            badge.addSubview(label)
            badge.isHidden = true
        }

        func attach(_ view: BoardMetalView) {
            if badge.superview !== view { view.addSubview(badge) }
            self.view = view
            controller.wake = { [weak view] in view?.wake() }
        }

        func nextFrame(_ seconds: Double, size: CGSize) -> (scene: BoardScene, camera: OrbitCamera, style: RenderStyle, blackAtBottom: Bool, moving: Bool) {
            let ticking = controller.onFrame?(seconds) ?? false
            let turning = controller.camera.update(Float(seconds))
            let (scene, flying) = controller.scene(now: ProcessInfo.processInfo.systemUptime)
            placeLabel(size)
            // Reading the state again keeps the last camera step from being skipped.
            return (scene, controller.camera, controller.style, controller.blackAtBottom, ticking || turning || flying || controller.camera.isMoving)
        }

        func glass() -> (panes: [GlassPane], moving: Bool) { controller.glassNow(ProcessInfo.processInfo.systemUptime) }

        private func placeLabel(_ size: CGSize) {
            guard let arc = controller.arc, let text = controller.arcLabel, let at = controller.place(BoardGeometry.arcTop(arc), in: size) else {
                badge.isHidden = true
                return
            }
            if label.stringValue != text {
                label.stringValue = text
                label.sizeToFit()
            }
            let box = CGSize(width: label.frame.width + 18, height: 24)
            label.setFrameOrigin(CGPoint(x: 9, y: (24 - label.frame.height) / 2))
            badge.frame = CGRect(x: at.x - box.width / 2, y: size.height - at.y - box.height / 2, width: box.width, height: box.height)
            badge.isHidden = false
        }

        func pressed(_ key: BoardMetalView.Key) -> Bool {
            switch key {
            case .left: return controller.onKey?(.left) ?? false
            case .right: return controller.onKey?(.right) ?? false
            case .up: return controller.onKey?(.up) ?? false
            case .down: return controller.onKey?(.down) ?? false
            case .select: return controller.onKey?(.select) ?? false
            case .cancel: return controller.onKey?(.cancel) ?? false
            }
        }

        func describe(_ square: Square) -> String { controller.describe(square) }
        func frame(of square: Square, size: CGSize) -> CGRect { controller.frame(of: square, in: size) }

        func activate(_ square: Square) {
            var hit = OrbitCamera.Hit()
            hit.board = square
            if controller.position.piece(at: square) != nil { hit.piece = square }
            controller.onClick?(hit)
        }

        func clicked(at point: CGPoint, size: CGSize) { controller.click(at: point, in: size) }

        func hovered(at point: CGPoint?, size: CGSize) {
            let wasFree = controller.pointer.map { !controller.isCovered($0.point) } ?? false
            controller.pointer = point.map { ($0, size) }
            guard let point else { return }
            // A panel sets its own pointer.
            if controller.isCovered(point) {
                if wasFree { NSCursor.arrow.set() }
                return
            }
            (controller.hovered == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
        }

        func orbit(dx: CGFloat, dy: CGFloat) {
            controller.camera.orbit(dx: Float(dx), dy: Float(dy))
            controller.noteFreeOrbit()
        }

        func release(vx: CGFloat, vy: CGFloat) { controller.camera.release(vx: Float(vx), vy: Float(vy)) }
        func zoom(by factor: CGFloat) { controller.camera.zoom(by: Float(factor)) }
    }
}
