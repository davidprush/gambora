import AppKit
import GamboraCore
@testable import GamboraRenderer
import GamboraReplay
import SwiftUI
import XCTest
@testable import GamboraUI

final class HUDGeometryTests: XCTestCase {
    private let stages = [CGSize(width: 1100, height: 690), CGSize(width: 1440, height: 872), CGSize(width: 2560, height: 1410), CGSize(width: 640, height: 420)]

    func testClampKeepsPanelsInside() {
        for stage in stages {
            let area = HUDGeometry.area(stage, bottom: 50)
            for x in stride(from: -900.0, through: 3600, by: 171) {
                for y in stride(from: -700.0, through: 2400, by: 133) {
                    let rect = HUDGeometry.clamp(CGRect(x: x, y: y, width: 262, height: 190), in: area)
                    XCTAssertTrue(area.contains(rect), "\(rect) in \(area)")
                    XCTAssertEqual(rect.size, CGSize(width: 262, height: 190))
                }
            }
        }
    }

    func testAPanelTooLargeKeepsItsTitleBarInView() {
        let area = HUDGeometry.area(CGSize(width: 400, height: 300))
        XCTAssertEqual(HUDGeometry.clamp(CGRect(x: 90, y: 90, width: 296, height: 404), in: area).minY, area.minY)
    }

    func testSnapsToEdgesWithinTwelvePoints() {
        let area = HUDGeometry.area(CGSize(width: 1000, height: 800)), size = CGSize(width: 200, height: 100), guide = HUDGeometry.guide
        for offset in [-12.0, -5, 0, 7, 12] {
            let near = CGRect(origin: CGPoint(x: guide + offset, y: guide + offset), size: size)
            XCTAssertEqual(HUDGeometry.snap(near, in: area, neighbours: []).origin, CGPoint(x: guide, y: guide))
            let far = CGRect(origin: CGPoint(x: 1000 - guide - 200 + offset, y: 800 - guide - 100 + offset), size: size)
            XCTAssertEqual(HUDGeometry.snap(far, in: area, neighbours: []).origin, CGPoint(x: 784, y: 684))
        }
        for offset in [12.5, 30, 200] {
            let free = CGRect(origin: CGPoint(x: guide + offset, y: guide + offset), size: size)
            XCTAssertEqual(HUDGeometry.snap(free, in: area, neighbours: []), free)
        }
    }

    func testSnapsToNeighbours() {
        let area = HUDGeometry.area(CGSize(width: 1000, height: 800)), other = CGRect(x: 400, y: 300, width: 200, height: 120), size = CGSize(width: 150, height: 90)
        func snap(_ x: CGFloat, _ y: CGFloat) -> CGPoint { HUDGeometry.snap(CGRect(origin: CGPoint(x: x, y: y), size: size), in: area, neighbours: [other]).origin }
        XCTAssertEqual(snap(617, 306), CGPoint(x: 608, y: 300), "beside it, tops in line")
        XCTAssertEqual(snap(233, 341), CGPoint(x: 242, y: 330), "on the left, bottoms in line")
        XCTAssertEqual(snap(409, 419), CGPoint(x: 400, y: 428), "below it, left edges in line")
        XCTAssertEqual(snap(441, 211), CGPoint(x: 450, y: 202), "above it, right edges in line")
        XCTAssertEqual(snap(409, 650), CGPoint(x: 409, y: 650), "A panel far below does not feel it")
        XCTAssertEqual(snap(700, 500), CGPoint(x: 700, y: 500))
    }

    func testPositionSurvivesAnotherWindowSize() {
        let size = CGSize(width: 262, height: 120)
        for stage in stages {
            let area = HUDGeometry.area(stage, bottom: 50)
            for (x, y) in [(0.0, 0.0), (1, 1), (0.5, 0.25), (0.031, 0.97)] {
                let origin = HUDGeometry.origin(x: x, y: y, size, in: area)
                XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: origin, size: size)))
                let share = HUDGeometry.share(origin, size, in: area)
                XCTAssertEqual(share.x, x, accuracy: 1e-9)
                XCTAssertEqual(share.y, y, accuracy: 1e-9)
            }
        }
    }

    /// Quiet and normal text reach 4.5 to 1 at every opacity, whatever square lies behind the panel.
    func testTextStaysReadableOnAnyGlass() {
        func grey(_ hex: UInt32) -> Double {
            0.2126 * HUDContrast.linear(Double(hex >> 16 & 255) / 255) + 0.7152 * HUDContrast.linear(Double(hex >> 8 & 255) / 255) + 0.0722 * HUDContrast.linear(Double(hex & 255) / 255)
        }
        func encode(_ value: Double) -> Double { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }
        var worst = 100.0
        for isLight in [false, true] {
            let tint = encode(grey(isLight ? 0xFFFFFF : 0x101828)), texts = isLight ? [grey(0x121A29), grey(0x3C4A60)] : [grey(0xF2F6FC), grey(0xBAC6D8)]
            for opacity in stride(from: 0.20, through: 1.0, by: 0.01) {
                let limit = HUDContrast.limit(opacity: opacity, isLight: isLight)
                for board in stride(from: 0.0, through: 1.0, by: 0.05) {
                    let held = isLight ? max(board, limit) : min(board, limit)
                    let ground = HUDContrast.linear(opacity * tint + (1 - opacity) * encode(held))
                    for text in texts { worst = min(worst, HUDContrast.ratio(text, ground)) }
                }
            }
        }
        print(String(format: "Lowest text contrast on glass: %.2f to 1", worst))
        XCTAssertGreaterThanOrEqual(worst, 4.5)
    }
}

final class HUDSettingsTests: XCTestCase {
    /// Written by version 1.1.0, without a hud entry.
    private let old = #"{"theme":"dark","pieces":"brass","board":"slate","shadows":"medium","reflections":false,"coordinates":true,"proMotion":true,"orbitInertia":0.3,"zoomInertia":0.45,"flipsForBlack":true,"audio":{"isOn":true,"profile":"slate","volume":0.5,"isSpatial":false,"board":{"isOn":true,"volume":1},"alerts":{"isOn":false,"volume":0.85},"clock":{"isOn":true,"volume":0.7},"cues":{"isOn":true,"volume":0.7}},"legalMoves":true,"lastMove":true,"checkGlow":true,"glow":1,"showsHUD":true,"showsEvaluation":false,"showsMoves":true,"tier":"master","thinkingTime":2.5,"personality":"balanced","clockMinutes":15,"playerName":"Player"}"#

    func testSettingsOfVersion11LoadUnchanged() throws {
        let values = try JSONDecoder().decode(Preferences.self, from: Data(old.utf8))
        XCTAssertEqual(values.theme, .dark)
        XCTAssertEqual(values.audio.volume, 0.5)
        XCTAssertFalse(values.showsEvaluation)
        XCTAssertEqual(values.clockMinutes, 15)
        XCTAssertEqual(values.hud, HUDSettings(), "The panels start with their defaults")
        XCTAssertFalse(values.hud.isOn, "Classic Docked stays the default")
        for id in HUDPanelID.allCases { XCTAssertEqual(values.hud[id].glass, HUDGlass(opacity: 0.72, blur: 18)) }
    }

    func testVersion11CanReadNewSettings() throws {
        var values = Preferences()
        values.hud.isOn = true
        values.clockMinutes = 30
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(values)) as? [String: Any])
        let known = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), Set(known.keys).union(["hud", "accent", "coachAnnotations", "moveEffects", "phaseLighting", "coachMode", "sparring", "passPlayAutoRotate", "hasSeenIntro", "showEmotes", "remoteReconnectExtended"]), "Only the later additive entries are new, and nothing was renamed")
        let panels = try XCTUnwrap((json["hud"] as? [String: Any])?["panels"] as? [String: [String: Any]])
        XCTAssertEqual(Set(panels.keys), Set(HUDPanelID.allCases.map(\.rawValue)))
        XCTAssertEqual(panels["chat"]?["opacity"] as? Double, 0.72)
        XCTAssertEqual(panels["chat"]?["blur"] as? Double, 18)
    }

    func testRoundTrip() throws {
        var hud = HUDSettings(preset: .tactical)
        hud.isOn = true
        hud[.moves].mode = .minimized
        hud[.moves].resume = .shaded
        hud[.moves].x = 0.25
        hud[.moves].y = 0.75
        hud[.moves].glass = .solid
        hud[.chat].glass = HUDGlass(opacity: 0.55, blur: 22)
        hud[.clocks].order = 7
        XCTAssertEqual(try JSONDecoder().decode(HUDSettings.self, from: JSONEncoder().encode(hud)), hud)
    }

    func testBrokenEntriesFallBackOneByOne() throws {
        let text = #"{"isOn":true,"preset":"future","panels":{"moves":{"mode":"floating","opacity":9,"blur":-4,"x":0.5},"clocks":"none","chat":{"opacity":"thick","blur":12},"radar":{"mode":"hidden"}}}"#
        let hud = try JSONDecoder().decode(HUDSettings.self, from: Data(text.utf8))
        XCTAssertTrue(hud.isOn)
        XCTAssertEqual(hud.preset, .immersive)
        XCTAssertEqual(hud[.moves].mode, .expanded)
        XCTAssertEqual(hud[.moves].glass, HUDGlass(opacity: 1, blur: 0), "Values outside the range are held at its ends")
        XCTAssertNil(hud[.moves].x, "Half a position is no position")
        XCTAssertEqual(hud[.clocks], HUDPanelState(mode: .expanded))
        XCTAssertEqual(hud[.chat].glass, HUDGlass(opacity: 0.72, blur: 12))
    }

    func testGlassStaysInRange() {
        XCTAssertEqual(HUDGlass(opacity: 0, blur: 99), HUDGlass(opacity: 0.20, blur: 30))
        XCTAssertEqual(HUDGlass(opacity: 7, blur: -1), HUDGlass(opacity: 1, blur: 0))
        XCTAssertEqual(HUDGlass(opacity: .nan, blur: .infinity), .frosted)
    }
}

@MainActor
final class HUDPanelManagerTests: XCTestCase {
    private let stage = CGSize(width: 1440, height: 872)

    private func manager(_ settings: AppSettings? = nil) -> HUDPanelManager {
        let hud = HUDPanelManager(settings: settings ?? AppSettings(defaults: nil))
        hud.reducesTransparency = false
        hud.setOn(true)
        return hud
    }

    func testShadeMinimizeHideAndRestore() {
        let hud = manager(), open = hud.frame(.moves, in: stage)
        hud.toggleShade(.moves)
        XCTAssertEqual(hud.mode(.moves), .shaded)
        XCTAssertEqual(hud.frame(.moves, in: stage), CGRect(origin: open.origin, size: CGSize(width: open.width, height: HUDGeometry.titleBar)), "It rolls up in place")
        hud.minimize(.moves)
        XCTAssertEqual(hud.mode(.moves), .minimized)
        XCTAssertTrue(hud.minimized.contains(.moves))
        XCTAssertFalse(hud.floating.contains(.moves))
        hud.hide(.moves)
        XCTAssertTrue(hud.hidden.contains(.moves))
        hud.restore(.moves)
        XCTAssertEqual(hud.mode(.moves), .shaded, "It comes back as it was")
        hud.toggleShade(.moves)
        XCTAssertEqual(hud.frame(.moves, in: stage), open)
        hud.minimize(.moves)
        hud.restore(.moves)
        XCTAssertEqual(hud.mode(.moves), .expanded)
        XCTAssertEqual(hud.frame(.moves, in: stage), open)
        hud.toggle(.moves)
        XCTAssertEqual(hud.mode(.moves), .hidden)
        hud.toggle(.moves)
        XCTAssertEqual(hud.mode(.moves), .expanded)
    }

    func testEveryPanelCanBeBroughtBackFromEveryState() {
        let hud = manager()
        hud.isLANMatch = true
        for id in HUDPanelID.allCases {
            for step in [HUDPanelManager.minimize, HUDPanelManager.hide] {
                step(hud)(id)
                XCTAssertTrue(hud.minimized.contains(id) || hud.hidden.contains(id))
                hud.restore(id)
                XCTAssertTrue(hud.floating.contains(id))
                XCTAssertEqual(hud.floating.last, id, "A restored panel is in front")
            }
        }
    }

    func testRaise() {
        let hud = manager()
        for id in [HUDPanelID.clocks, .moves, .camera, .clocks] {
            hud.raise(id)
            XCTAssertEqual(hud.floating.last, id)
        }
        let order = hud.floating
        for _ in 0..<200 { hud.raise(.moves); hud.raise(.clocks) }
        XCTAssertEqual(hud.floating.last, .clocks)
        XCTAssertLessThanOrEqual(HUDPanelID.allCases.map { hud.layout[$0].order }.max()!, HUDPanelID.allCases.count, "Numbers do not grow for ever")
        XCTAssertEqual(order.count, hud.floating.count)
    }

    func testDragMovesClampsAndSnaps() {
        let hud = manager(), start = hud.frame(.clocks, in: stage), area = hud.area(in: stage)
        hud.drag(.clocks, by: CGSize(width: 300, height: 300), in: stage)
        XCTAssertEqual(hud.frame(.clocks, in: stage).origin, CGPoint(x: start.minX + 300, y: start.minY + 300))
        XCTAssertEqual(hud.floating.last, .clocks)
        // Offsets count from where the drag began, and the corner cannot be left.
        hud.drag(.clocks, by: CGSize(width: -900, height: 5_000), in: stage)
        let corner = hud.frame(.clocks, in: stage)
        XCTAssertTrue(area.contains(corner))
        XCTAssertEqual(corner.maxY, area.maxY, accuracy: 0.001)
        hud.drag(.clocks, by: CGSize(width: 9, height: 5), in: stage)
        XCTAssertEqual(hud.frame(.clocks, in: stage).minX, HUDGeometry.guide, accuracy: 0.001, "It snaps to the edge")
        hud.drag(.clocks, by: CGSize(width: 9, height: 5), in: stage, isFree: true)
        XCTAssertEqual(hud.frame(.clocks, in: stage).minX, HUDGeometry.guide + 9, accuracy: 0.001, "Option places it freely")
        XCTAssertEqual(hud.frame(.clocks, in: stage).minY, HUDGeometry.guide + 5, accuracy: 0.001)
        hud.drag(.clocks, by: CGSize(width: -40, height: -40), in: stage, isFree: true)
        XCTAssertEqual(hud.frame(.clocks, in: stage).origin, CGPoint(x: HUDGeometry.margin, y: HUDGeometry.margin), "Free placement still ends at the edge")
        hud.endDrag()
        XCTAssertNil(hud.drag)
    }

    func testPanelsStayInsideInEveryWindowAndPreset() {
        let hud = manager()
        hud.isLANMatch = true
        for preset in [HUDPreset.immersive, .tactical, .broadcast] {
            hud.apply(preset)
            for id in HUDPanelID.allCases { hud.restore(id) }
            hud.drag(.chat, by: CGSize(width: 2_000, height: 2_000), in: CGSize(width: 2560, height: 1410))
            hud.endDrag()
            for size in [CGSize(width: 1100, height: 692), stage, CGSize(width: 2560, height: 1410), CGSize(width: 730, height: 600)] {
                for id in HUDPanelID.allCases { XCTAssertTrue(hud.area(in: size).insetBy(dx: -0.01, dy: -0.01).contains(hud.frame(id, in: size)), "\(id) in \(size)") }
            }
        }
    }

    func testPresetPanelsDoNotOverlap() {
        let hud = manager()
        for preset in [HUDPreset.immersive, .tactical, .broadcast] {
            hud.apply(preset)
            for size in [CGSize(width: 1100, height: 720), stage] {
                let frames = hud.floating.map { hud.frame($0, in: size) }
                for (index, frame) in frames.enumerated() { for other in frames[(index + 1)...] { XCTAssertFalse(frame.intersects(other), "\(preset) at \(size)") } }
            }
        }
    }

    func testPresetsAndReset() {
        let hud = manager()
        hud.setGlass(.clear, of: .moves)
        hud.drag(.moves, by: CGSize(width: -400, height: 200), in: stage)
        hud.endDrag()
        hud.apply(.broadcast)
        XCTAssertEqual(Set(hud.floating), [.clocks, .camera])
        XCTAssertEqual(hud.layout[.moves].glass, .clear, "A preset keeps the look")
        XCTAssertNil(hud.layout[.moves].x)
        hud.apply(.tactical)
        XCTAssertEqual(Set(hud.floating), [.evaluation, .moves, .captured, .clocks])
        hud.apply(.classic)
        XCTAssertFalse(hud.isOn)
        XCTAssertTrue(hud.floating.isEmpty)
        hud.setOn(true)
        XCTAssertEqual(hud.layout.preset, .tactical, "The classic layout does not forget the last one")
        hud.reset()
        XCTAssertEqual(hud.layout[.moves].glass, .frosted, "Reset also brings the default look")
        XCTAssertTrue(hud.isOn)
    }

    func testEachPanelHasItsOwnGlass() {
        let hud = manager()
        hud.setGlass(HUDGlass(opacity: 0.4, blur: 3), of: .chat)
        XCTAssertEqual(hud.glass(.clocks), .frosted)
        hud.applyGlassToAll(from: .chat)
        for id in HUDPanelID.allCases { XCTAssertEqual(hud.glass(id), HUDGlass(opacity: 0.4, blur: 3)) }
        hud.resetGlass(.moves)
        XCTAssertEqual(hud.glass(.moves), .frosted)
        XCTAssertEqual(hud.glass(.chat).blur, 3)
        hud.reducesTransparency = true
        XCTAssertEqual(hud.glass(.chat), HUDGlass(opacity: 1, blur: 0), "Reduce Transparency makes every panel solid")
        XCTAssertTrue(hud.panes(in: stage, isLight: false).allSatisfy { $0.blur == 0 })
        XCTAssertEqual(hud.layout[.chat].glass.blur, 3, "The own setting is kept for later")
    }

    func testLayoutIsRememberedAndSlidersSaveOnce() throws {
        let name = "gambora-hud-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults), hud = manager(settings)
        hud.drag(.clocks, by: CGSize(width: 200, height: 150), in: stage)
        XCTAssertNil(settings.values.hud[.clocks].x, "Nothing is written while the pointer is down")
        hud.endDrag()
        hud.minimize(.moves)
        hud.setGlass(HUDGlass(opacity: 0.3, blur: 6), of: .evaluation, isFinal: false)
        XCTAssertEqual(settings.values.hud[.evaluation].glass, .frosted)
        hud.commit()
        let again = HUDPanelManager(settings: AppSettings(defaults: defaults))
        XCTAssertTrue(again.isOn, "The last mode is remembered")
        XCTAssertEqual(again.layout, hud.layout)
        XCTAssertEqual(again.frame(.clocks, in: stage), hud.frame(.clocks, in: stage))
        XCTAssertEqual(again.glass(.evaluation).blur, 6)
    }

    func testMatchPanelsExistOnlyInAMatch() {
        let hud = manager()
        XCTAssertFalse(hud.minimized.contains(.chat))
        XCTAssertFalse(hud.hidden.contains(.lanStatus))
        hud.isLANMatch = true
        XCTAssertTrue(hud.minimized.contains(.chat))
        hud.isReconnecting = true
        XCTAssertTrue(hud.floating.contains(.lanStatus), "A lost connection shows itself")
        hud.isReconnecting = false
        XCTAssertFalse(hud.floating.contains(.lanStatus))
        hud.setOn(false)
        XCTAssertEqual(hud.minimized, [.chat], "The classic layout has only the chat")
        XCTAssertTrue(hud.floating.isEmpty)
    }
}

/// A test process is never the active app, so its window says it has the keyboard. SwiftUI ignores drags otherwise.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

private final class KeyHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The real window with the live Metal view.
@MainActor
final class HUDWindowTests: XCTestCase {
    private func model() throws -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gambora-tests-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(settings: AppSettings(defaults: nil), archive: try ArchiveStore(folder: folder), quiet: true)
        model.hud.reducesTransparency = false
        model.start(opponent: .local, side: .white, minutes: 0)
        return model
    }

    private func open(_ model: AppModel, _ size: CGSize = CGSize(width: 1280, height: 800)) throws -> NSWindow {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        try RendererStore.shared.loadNow()
        let window = KeyWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = KeyHost(rootView: RootView(model: model).frame(width: size.width, height: size.height))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        spin(0.4)
        return window
    }

    private func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func boards(_ view: NSView) -> [BoardMetalView] { (view as? BoardMetalView).map { [$0] } ?? view.subviews.flatMap(boards) }

    /// Sends a click or drag through the window as the pointer would. Points count from the top left of the content.
    private func press(_ window: NSWindow, _ points: [CGPoint], flags: NSEvent.ModifierFlags = []) {
        let height = window.contentView!.bounds.height
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: height - point.y), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            spin(0.03)
        }
        send(.leftMouseDown, points[0])
        for point in points.dropFirst() { send(.leftMouseDragged, point) }
        send(.leftMouseUp, points.last!)
        spin(0.1)
    }

    func testTheBoardKeepsItsMetalViewWhenTheLayoutChanges() throws {
        let model = try model(), window = try open(model)
        defer { window.close() }
        let view = try XCTUnwrap(boards(window.contentView!).first), small = view.bounds.size
        model.select(Squares.parse("g1"))
        model.board.select(.free, animated: false)
        let camera = model.board.camera
        var spent = [Double]()
        for turn in 0..<12 {
            let start = Date()
            model.toggleHUD()
            spin(0.001)
            window.contentView!.layoutSubtreeIfNeeded()
            spent.append(Date().timeIntervalSince(start) * 1000)
            let found = boards(window.contentView!)
            XCTAssertEqual(found.count, 1)
            XCTAssertTrue(found.first === view, "The same Metal view stays on the page")
            XCTAssertEqual(view.bounds.size, turn % 2 == 0 ? CGSize(width: 1280, height: 800) : small)
            XCTAssertEqual(view.drawableSize, view.convertToBacking(view.bounds.size), "The drawable follows in the same step")
            XCTAssertEqual(model.selection, Squares.parse("g1"))
            XCTAssertEqual(model.board.camera.zoom, camera.zoom)
            spin(0.2)
        }
        print("Layout change with a new frame, ms: " + spent.map { String(format: "%.1f", $0) }.joined(separator: ", "))
        // The quickest one counts, because other work on the Mac slows the rest.
        XCTAssertLessThan(spent.min()!, 100)
    }

    func testPointerDragsPanelsAndClicksDoNotReachTheBoardBehind() throws {
        let model = try model()
        model.hud.setOn(true)
        let window = try open(model), stage = CGSize(width: 1280, height: 800)
        defer { window.close() }
        let start = model.hud.frame(.clocks, in: stage), grab = CGPoint(x: start.minX + 40, y: start.minY + 14)
        press(window, [grab, CGPoint(x: grab.x + 60, y: grab.y + 70), CGPoint(x: grab.x + 420, y: grab.y + 480)])
        let end = model.hud.frame(.clocks, in: stage)
        XCTAssertEqual(end.minX, start.minX + 420, accuracy: 13)
        XCTAssertEqual(end.minY, start.minY + 480, accuracy: 13)
        XCTAssertNil(model.hud.drag, "The drag ended")
        XCTAssertNotNil(model.settings.values.hud[.clocks].x, "and was saved")

        // A white piece lies behind the panel. A click on the panel must not pick it.
        let covered = (0..<16).first { square in
            let at = model.board.frame(of: square, in: stage)
            return end.insetBy(dx: 14, dy: 4).contains(CGPoint(x: at.midX, y: at.midY)) && at.midY > end.minY + HUDGeometry.titleBar
        }
        let square = try XCTUnwrap(covered, "The panel covers a piece"), at = model.board.frame(of: square, in: stage)
        press(window, [CGPoint(x: at.midX, y: at.midY)])
        XCTAssertNil(model.selection)
        XCTAssertTrue(model.board.isCovered(CGPoint(x: at.midX, y: at.midY)))
        model.hud.hide(.clocks)
        spin(0.3)
        press(window, [CGPoint(x: at.midX, y: at.midY)])
        XCTAssertNotNil(model.selection, "Without the panel the same click picks a piece")
    }

    func testTitleBarButtons() throws {
        let model = try model()
        model.hud.setOn(true)
        let window = try open(model), stage = CGSize(width: 1280, height: 800)
        defer { window.close() }
        // The four buttons stand at the right end, 26 points apart.
        func button(_ index: Int) -> CGPoint {
            let frame = model.hud.frame(.moves, in: stage)
            return CGPoint(x: frame.maxX - 7 - 10.5 - CGFloat(3 - index) * 26, y: frame.minY + 16)
        }
        press(window, [button(0)])
        XCTAssertEqual(model.hud.mode(.moves), .shaded)
        press(window, [button(0)])
        XCTAssertEqual(model.hud.mode(.moves), .expanded)
        press(window, [button(2)])
        XCTAssertEqual(model.hud.appearance, .moves)
        model.hud.close()
        spin(0.1)
        press(window, [button(1)])
        XCTAssertEqual(model.hud.mode(.moves), .minimized)
        spin(0.3)
        let pill = try XCTUnwrap(model.hud.chrome["pill.moves"])
        press(window, [CGPoint(x: pill.midX, y: pill.midY)])
        XCTAssertEqual(model.hud.mode(.moves), .expanded, "Its pill brings it back")
        spin(0.3)
        press(window, [button(3)])
        XCTAssertEqual(model.hud.mode(.moves), .hidden)
    }

    func testTheKeyIsOffWhileTypingOrAsking() throws {
        let model = try model()
        XCTAssertTrue(model.canToggleHUD)
        model.isTyping = true
        XCTAssertFalse(model.canToggleHUD)
        model.isTyping = false
        model.beginMoveEntry()
        XCTAssertFalse(model.canToggleHUD)
        model.showsMoveEntry = false
        for tab in [AppTab.lan, .replay, .ai] {
            model.tab = tab
            XCTAssertFalse(model.canToggleHUD)
        }
    }

    func testLettersGoToTheTextFieldBeforeAnyMenu() {
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        func key(_ letter: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 3)!
        }
        for letter in "f5F" { XCTAssertTrue(TypingKeys.deliver(key(String(letter)), to: text)) }
        XCTAssertEqual(text.string, "f5F")
        XCTAssertFalse(TypingKeys.deliver(key("f", .command), to: text), "Real shortcuts still reach the menu")
        XCTAssertFalse(TypingKeys.deliver(key("\r"), to: text))
        XCTAssertFalse(TypingKeys.deliver(key("f"), to: NSView()), "On the board the key belongs to the menu")
    }

    func testEveryLayoutDrawsInBothThemes() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        try RendererStore.shared.loadNow()
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            for preset in HUDPreset.allCases {
                let model = try model(), size = CGSize(width: 1100, height: 720)
                model.settings.values.theme = name == .aqua ? .light : .dark
                model.hud.apply(preset)
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: 0), size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: name)
                let host = NSHostingView(rootView: RootView(model: model).environment(\.stillBoard, true).frame(width: size.width, height: size.height))
                host.sizingOptions = []
                window.contentView = host
                window.setContentSize(size)
                spin(0.15)
                XCTAssertEqual(model.board.glass.isEmpty, preset == .classic, "The board knows its glass")
                if preset != .classic { XCTAssertNotNil(model.hud.chrome["dock"]) }
                for pane in model.board.glass { XCTAssertTrue(CGRect(origin: .zero, size: size).contains(pane.rect), pane.id) }
                window.close()
            }
        }
    }
}

final class GlassTests: XCTestCase {
    private func bytes(_ image: CGImage) -> [UInt8] { [UInt8](image.dataProvider!.data! as Data) }

    func testGlassChangesOnlyWhatIsBehindIt() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try SceneRenderer(), scene = BoardScene(.start), camera = OrbitCamera(preset: .white)
        let pane = GlassPane(id: "a", rect: CGRect(x: 120, y: 100, width: 200, height: 120), blur: 18)
        let plain = bytes(try renderer.image(scene, camera: camera, width: 1200, height: 800)), glazed = bytes(try renderer.image(scene, camera: camera, width: 1200, height: 800, glass: [pane]))
        /// Mean step from one pixel to the next, which blur takes away.
        func detail(_ data: [UInt8], _ rect: CGRect) -> Double {
            var sum = 0.0, count = 0.0
            for y in Int(rect.minY)..<Int(rect.maxY) { for x in Int(rect.minX)..<Int(rect.maxX) {
                let i = (y * 1200 + x) * 4 + 1
                sum += abs(Double(data[i]) - Double(data[i + 4]))
                count += 1
            } }
            return sum / count
        }
        let inside = CGRect(x: 280, y: 240, width: 320, height: 160)
        XCTAssertLessThan(detail(glazed, inside), detail(plain, inside) * 0.35)
        // Away from the glass and its shadow every pixel is the same.
        for y in stride(from: 560, to: 800, by: 1) { for x in stride(from: 0, to: 1200, by: 1) where plain[(y * 1200 + x) * 4 + 1] != glazed[(y * 1200 + x) * 4 + 1] { return XCTFail("changed at \(x), \(y)") } }
    }

    func testEachPaneHasItsOwnBlurAndNoBlurIsSharp() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try SceneRenderer(), scene = BoardScene(.start), camera = OrbitCamera(preset: .white)
        let plain = bytes(try renderer.image(scene, camera: camera, width: 1200, height: 800))
        var last = -1.0
        for blur in [0.0, 4, 18, 30] {
            let pane = GlassPane(id: "a", rect: CGRect(x: 100, y: 80, width: 400, height: 240), blur: blur), data = bytes(try renderer.image(scene, camera: camera, width: 1200, height: 800, glass: [pane]))
            var change = 0.0
            for y in 200..<600 { for x in 240..<960 { change += abs(Double(data[(y * 1200 + x) * 4 + 1]) - Double(plain[(y * 1200 + x) * 4 + 1])) } }
            XCTAssertGreaterThan(change, last, "blur \(blur)")
            if blur == 0 { XCTAssertEqual(change, 0) }
            last = change
        }
    }

    /// The board at 2560 x 1600 with high shadows and every panel open at the strongest blur.
    func testSustainedFrameTimeWithEveryPanelOpen() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try SceneRenderer()
        var game = Game()
        for san in ["e4", "e5", "Nf3", "Nc6", "Bc4", "Nf6"] { game.play(san: san) }
        var scene = BoardScene(game.position)
        for move in game.position.legalMoves(from: Squares.parse("f3")!) { scene.mark(move.to, move.isCapture ? .capture : .move) }
        let panels: [GlassPane] = MainActor.assumeIsolated {
            let hud = HUDPanelManager(settings: AppSettings(defaults: nil)), stage = CGSize(width: 1280, height: 800)
            hud.reducesTransparency = false
            hud.setOn(true)
            hud.isLANMatch = true
            for id in HUDPanelID.allCases {
                hud.restore(id)
                hud.setGlass(HUDGlass(opacity: 0.2, blur: 30), of: id)
            }
            return hud.panes(in: stage, isLight: false)
        }
        XCTAssertEqual(panels.count, HUDPanelID.allCases.count)
        func time(_ glass: [GlassPane]) throws -> Double {
            try (0..<3).map { _ in try renderer.sustainedFrameTime([scene], camera: OrbitCamera(), style: RenderStyle(), frames: 210, width: 2560, height: 1600, glass: glass) }.min()!
        }
        let classic = try time([]), usual = try time(panels.map { GlassPane(id: $0.id, rect: $0.rect, blur: 18) }.dropLast(4)), full = try time(panels)
        print(String(format: "Sustained at 2560 x 1600, high shadows: %.2f ms classic, %.2f ms with 6 panels at 18 pt, %.2f ms with all 10 at 30 pt", classic * 1000, usual * 1000, full * 1000))
        XCTAssertLessThan(full, 1.0 / 60)
    }
}
