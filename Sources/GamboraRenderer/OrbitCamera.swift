import Foundation
import GamboraCore
import simd

public enum CameraPreset: Int, CaseIterable, Codable, Sendable, Identifiable {
    case white = 1, black, overhead, cinematic, free
    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .white: return "White"
        case .black: return "Black"
        case .overhead: return "Overhead Tactical"
        case .cinematic: return "Low Cinematic"
        case .free: return "Free Orbit"
        }
    }

    public var caption: String {
        switch self {
        case .white: return "Classic white · 3/4 perspective"
        case .black: return "Black's side · 3/4 perspective"
        case .overhead: return "Overhead tactical · near top-down"
        case .cinematic: return "Low cinematic · rim-lit silhouettes"
        case .free: return "Free orbit · smooth zoom"
        }
    }

    /// Yaw and pitch in degrees, zoom, and look-at height. Overhead and cinematic face the player's own side.
    func pose(blackAtBottom: Bool) -> (yaw: Float, pitch: Float, zoom: Float, height: Float) {
        let turn: Float = blackAtBottom ? 180 : 0
        switch self {
        case .white: return (9, 37, 1.0, -0.45)
        case .black: return (189, 37, 1.0, -0.45)
        case .overhead: return (turn, 83, 0.93, -0.2)
        case .cinematic: return (turn + 7, 9.5, 1.12, 0.55)
        case .free: return (turn + 36, 27, 1.0, -0.3)
        }
    }
}

/// Orbit camera with damped motion. Input moves the goal, and the view follows it at any frame rate.
public struct OrbitCamera: Equatable, Sendable {
    public static let zoomRange: ClosedRange<Float> = 0.6...2.4
    static let pitchRange: ClosedRange<Float> = 4 * .pi / 180...88 * .pi / 180
    static let fieldOfView: Float = 30 * .pi / 180
    static let baseDistance: Float = 18.6

    struct Pose: Equatable, Sendable { var yaw: Float, pitch: Float, zoom: Float, height: Float }

    var goal: Pose
    var current: Pose
    /// Radians per second kept after a drag ends.
    private var spin = SIMD2<Float>(0, 0)
    private(set) public var preset: CameraPreset
    /// 0 follows the hand at once, 1 glides longest.
    public var orbitInertia: Float = 0.55
    public var zoomInertia: Float = 0.45

    public init(preset: CameraPreset = .white, blackAtBottom: Bool = false) {
        let p = OrbitCamera.pose(preset, blackAtBottom)
        goal = p
        current = p
        self.preset = preset
    }

    private static func pose(_ preset: CameraPreset, _ blackAtBottom: Bool) -> Pose {
        let p = preset.pose(blackAtBottom: blackAtBottom)
        return Pose(yaw: p.yaw * .pi / 180, pitch: p.pitch * .pi / 180, zoom: p.zoom, height: p.height)
    }

    public var zoom: Float { current.zoom }
    public var yaw: Float { current.yaw }
    public var pitch: Float { current.pitch }

    public mutating func select(_ preset: CameraPreset, blackAtBottom: Bool = false, animated: Bool = true) {
        self.preset = preset
        spin = SIMD2(0, 0)
        var next = OrbitCamera.pose(preset, blackAtBottom)
        // Turn the short way round.
        let turn = 2 * Float.pi
        next.yaw += ((current.yaw - next.yaw) / turn).rounded() * turn
        goal = next
        if !animated { current = next }
    }

    /// Drag distance in points. A full view width turns the board about half way.
    public mutating func orbit(dx: Float, dy: Float) {
        goal.yaw -= dx * 0.0055
        goal.pitch = min(max(goal.pitch + dy * 0.0045, OrbitCamera.pitchRange.lowerBound), OrbitCamera.pitchRange.upperBound)
        spin = SIMD2(0, 0)
        preset = .free
    }

    /// Lets the board keep turning after the hand lets go. Speed is in points per second.
    public mutating func release(vx: Float, vy: Float) {
        let keep = orbitInertia * 0.55
        spin = SIMD2(-vx * 0.0055, vy * 0.0045) * keep
        let length = simd_length(spin)
        if length > 5 { spin *= 5 / length }
    }

    /// Multiplies the zoom, kept within 0.6x to 2.4x.
    public mutating func zoom(by factor: Float) {
        guard factor.isFinite, factor > 0 else { return }
        goal.zoom = min(max(goal.zoom * factor, OrbitCamera.zoomRange.lowerBound), OrbitCamera.zoomRange.upperBound)
    }

    public var isMoving: Bool {
        simd_length(spin) > 0.002 || abs(goal.yaw - current.yaw) > 0.0004 || abs(goal.pitch - current.pitch) > 0.0004
            || abs(goal.zoom - current.zoom) > 0.0006 || abs(goal.height - current.height) > 0.001
    }

    /// Advances by real time, so 60 Hz and 120 Hz give the same path.
    @discardableResult
    public mutating func update(_ dt: Float) -> Bool {
        guard isMoving else {
            current = goal
            return false
        }
        if simd_length(spin) > 0.002 {
            goal.yaw += spin.x * dt
            goal.pitch = min(max(goal.pitch + spin.y * dt, OrbitCamera.pitchRange.lowerBound), OrbitCamera.pitchRange.upperBound)
            spin *= exp(-dt * mix(9, 2.2, orbitInertia))
        } else {
            spin = SIMD2(0, 0)
        }
        let follow = 1 - exp(-dt * mix(26, 5.5, orbitInertia)), zoomFollow = 1 - exp(-dt * mix(26, 5.5, zoomInertia))
        current.yaw += (goal.yaw - current.yaw) * follow
        current.pitch += (goal.pitch - current.pitch) * follow
        current.height += (goal.height - current.height) * follow
        current.zoom += (goal.zoom - current.zoom) * zoomFollow
        return true
    }

    // MARK: Matrices

    var target: SIMD3<Float> { SIMD3(0, current.height, 0) }

    func eye(aspect: Float) -> SIMD3<Float> {
        // Narrow views step back so the whole board stays in frame.
        let distance = OrbitCamera.baseDistance / current.zoom * max(1, 1.42 / max(aspect, 0.3))
        return target + SIMD3(sin(current.yaw) * cos(current.pitch), sin(current.pitch), cos(current.yaw) * cos(current.pitch)) * distance
    }

    func viewProjection(aspect: Float) -> Mat4 {
        let eye = eye(aspect: aspect)
        let up = SIMD3<Float>(-sin(current.yaw), 0, -cos(current.yaw)) * sin(current.pitch) + SIMD3(0, cos(current.pitch), 0)
        return Mat4.perspective(fovY: OrbitCamera.fieldOfView, aspect: aspect, near: 0.5, far: 80) * Mat4.look(from: eye, to: target, up: up)
    }

    /// Position in a view with a top-left origin and unit size, or nil behind the camera.
    public func project(_ world: SIMD3<Float>, aspect: Float) -> SIMD2<Float>? {
        let clip = viewProjection(aspect: aspect) * Vec4(world, 1)
        guard clip.w > 0.01 else { return nil }
        return SIMD2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5)
    }

    func ray(_ point: SIMD2<Float>, aspect: Float) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let inverse = viewProjection(aspect: aspect).inverse
        let ndc = SIMD2(point.x * 2 - 1, 1 - point.y * 2)
        func at(_ z: Float) -> SIMD3<Float> {
            let p = inverse * Vec4(ndc.x, ndc.y, z, 1)
            return SIMD3(p.x, p.y, p.z) / p.w
        }
        let near = at(0)
        return (near, simd_normalize(at(1) - near))
    }

    // MARK: Picking

    public struct Hit: Equatable, Sendable {
        /// Square of the first piece the ray meets.
        public var piece: Square?
        /// Square where the ray meets the board itself.
        public var board: Square?
        public init() {}
    }

    /// Finds what lies under a point given in unit view coordinates with a top-left origin.
    public func pick(_ point: SIMD2<Float>, aspect: Float, position: Position) -> Hit {
        let (origin, direction) = ray(point, aspect: aspect)
        var hit = Hit()
        if direction.y < -1e-5 {
            let p = origin - direction * (origin.y / direction.y)
            hit.board = BoardGeometry.square(at: SIMD2(p.x, p.z))
        }
        var nearest = Float.infinity
        for (square, piece) in position.pieces {
            let size = PieceMeshes.size(piece.kind), centre = BoardGeometry.centre(square)
            // A wide foot and a slimmer body follow the silhouette better than one cylinder.
            for (radius, height) in [(size.radius, size.height * 0.28), (size.radius * 0.62, size.height)] {
                if let t = OrbitCamera.cylinder(origin, direction, centre, radius, height), t < nearest {
                    nearest = t
                    hit.piece = square
                }
            }
        }
        return hit
    }

    private static func cylinder(_ o: SIMD3<Float>, _ d: SIMD3<Float>, _ c: SIMD3<Float>, _ r: Float, _ h: Float) -> Float? {
        let p = SIMD2(o.x - c.x, o.z - c.z), v = SIMD2(d.x, d.z)
        let a = simd_dot(v, v), b = simd_dot(p, v), k = simd_dot(p, p) - r * r
        if a > 1e-9 {
            let root = b * b - a * k
            if root >= 0 {
                let t = (-b - root.squareRoot()) / a
                if t > 0, (0...h).contains(o.y + d.y * t) { return t }
            }
        }
        if abs(d.y) > 1e-6 {
            let t = (h - o.y) / d.y, q = p + v * t
            if t > 0, simd_dot(q, q) <= r * r { return t }
        }
        return nil
    }
}
