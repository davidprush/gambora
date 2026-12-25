import Foundation
import simd

struct MeshVertex {
    /// w holds the accent flag: 1 on collars and finials that may take a second material.
    var position: Vec4
    var normal: Vec4
}

struct MeshData {
    var vertices: [MeshVertex] = []
    var indices: [UInt32] = []

    mutating func append(_ other: MeshData) {
        let base = UInt32(vertices.count)
        vertices += other.vertices
        indices += other.indices.map { $0 + base }
    }

    var bounds: (low: Vec3, high: Vec3) {
        var low = Vec3(repeating: .infinity), high = -low
        for v in vertices {
            let p = Vec3(v.position.x, v.position.y, v.position.z)
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        return (low, high)
    }
}

/// Pieces come in three levels: fine for portraits, middle for close views, and light for the whole board, shadows and reflections.
enum MeshDetail {
    case fine, middle, light
    @TaskLocal static var level = MeshDetail.fine

    /// Segments around a lathe shape, out of 96.
    var segments: Int { self == .fine ? 96 : self == .middle ? 72 : 54 }
    /// Size of a sculpting cell against the fine one.
    var cell: Float { self == .fine ? 1 : self == .middle ? 1.4 : 1.7 }
    /// How far the outline may stray when points are dropped.
    var tolerance: Float { self == .middle ? 0.00035 : 0.0011 }
}

/// A silhouette drawn from the axis outward and upward, then revolved. Corners sharper than 35 degrees stay crisp.
struct Profile {
    private(set) var points: [Vec2] = []
    private(set) var accents: [Bool] = []
    var accent = false

    init(_ r: Float, _ y: Float) { add(Vec2(r, y)) }

    private mutating func add(_ p: Vec2) {
        if let last = points.last, simd_distance(last, p) < 1e-5 { return }
        points.append(p)
        accents.append(accent)
    }

    mutating func line(_ r: Float, _ y: Float) { add(Vec2(r, y)) }

    /// Quadratic curve through one control point.
    mutating func curve(_ cr: Float, _ cy: Float, _ r: Float, _ y: Float, steps: Int = 10) {
        let a = points[points.count - 1], c = Vec2(cr, cy), b = Vec2(r, y)
        for i in 1...steps {
            let t = Float(i) / Float(steps), u = 1 - t
            add(a * (u * u) + c * (2 * u * t) + b * (t * t))
        }
    }

    /// Cubic curve with two control points.
    mutating func sweep(_ r1: Float, _ y1: Float, _ r2: Float, _ y2: Float, _ r: Float, _ y: Float, steps: Int = 22) {
        let a = points[points.count - 1], c = Vec2(r1, y1), d = Vec2(r2, y2), b = Vec2(r, y)
        for i in 1...steps {
            let t = Float(i) / Float(steps), u = 1 - t
            add(a * (u * u * u) + c * (3 * u * u * t) + d * (3 * u * t * t) + b * (t * t * t))
        }
    }

    /// A rounded ring that bulges to the given radius and comes back to the end radius.
    mutating func ring(_ radius: Float, height: Float, to end: Float) {
        let y = points[points.count - 1].y
        let inner = radius - height * 0.5
        line(inner, y)
        for i in 1...10 {
            let a = -Float.pi / 2 + Float.pi * Float(i) / 10
            add(Vec2(inner + cos(a) * height * 0.5, y + height * 0.5 + sin(a) * height * 0.5))
        }
        line(end, y + height)
    }

    /// Arc of a sphere centred on the axis, from the current point to the top.
    mutating func ball(centre: Float, radius: Float, steps: Int = 20) {
        let from = points[points.count - 1]
        let start = atan2(from.y - centre, from.x)
        for i in 1...steps {
            let a = mix(start, .pi / 2, Float(i) / Float(steps))
            add(Vec2(max(0, cos(a) * radius), centre + sin(a) * radius))
        }
    }

    /// Drops points where the outline hardly bends.
    private func simplified() -> Profile {
        guard points.count > 4 else { return self }
        var kept = self
        kept.points = [points[0]]
        kept.accents = [accents[0]]
        for i in 1..<points.count {
            let isLast = i == points.count - 1
            if !isLast, accents[i] == accents[i + 1], accents[i] == kept.accents.last! || kept.points.count == 1 {
                let a = kept.points.last!, d = simd_normalize(points[i + 1] - a)
                var bend: Float = 0
                for j in (points[...i].lastIndex(of: a) ?? 0)...i { bend = max(bend, abs((points[j] - a).x * d.y - (points[j] - a).y * d.x)) }
                if bend < MeshDetail.level.tolerance { continue }
            }
            kept.points.append(points[i])
            kept.accents.append(accents[i])
        }
        return kept
    }

    func revolved(segments: Int = 96) -> MeshData {
        let level = MeshDetail.level
        return level == .fine ? spun(segments: segments) : simplified().spun(segments: max(16, segments * level.segments / 96))
    }

    private func spun(segments: Int) -> MeshData {
        var rows = [(p: Vec2, n: Vec2, accent: Bool)]()
        func normal(_ i: Int) -> Vec2 {
            let d = points[i + 1] - points[i]
            return simd_normalize(Vec2(d.y, -d.x))
        }
        let last = points.count - 1
        var strips = [(Int, Int)]()
        for i in 0..<last {
            let n = normal(i)
            let before = i > 0 ? normal(i - 1) : n, after = i < last - 1 ? normal(i + 1) : n
            let limit = cos(Float(35) * .pi / 180)
            let start = simd_dot(before, n) > limit ? simd_normalize(before + n) : n
            let end = simd_dot(after, n) > limit ? simd_normalize(after + n) : n
            rows.append((points[i], start, accents[i + 1]))
            rows.append((points[i + 1], end, accents[i + 1]))
            strips.append((rows.count - 2, rows.count - 1))
        }
        var mesh = MeshData()
        for row in rows {
            for s in 0...segments {
                let a = Float(s) / Float(segments) * 2 * .pi
                let c = cos(a), z = sin(a)
                mesh.vertices.append(MeshVertex(position: Vec4(row.p.x * c, row.p.y, row.p.x * z, row.accent ? 1 : 0),
                                                normal: Vec4(row.n.x * c, row.n.y, row.n.x * z, 0)))
            }
        }
        let width = UInt32(segments + 1)
        for (a, b) in strips {
            for s in 0..<UInt32(segments) {
                let i = UInt32(a) * width + s, j = UInt32(b) * width + s
                mesh.indices += [i, j, i + 1, i + 1, j, j + 1]
            }
        }
        return mesh
    }
}

// MARK: - Signed distance sculpting

/// Shapes for the parts that cannot be turned on a lathe.
enum Shape {
    @inline(__always) static func sphere(_ p: Vec3, _ c: Vec3, _ r: Float) -> Float { simd_distance(p, c) - r }

    /// Cone with rounded ends, the main sculpting stroke.
    @inline(__always) static func stroke(_ p: Vec3, _ a: Vec3, _ b: Vec3, _ r1: Float, _ r2: Float) -> Float {
        let ba = b - a, pa = p - a
        let h = min(max(simd_dot(pa, ba) / simd_dot(ba, ba), 0), 1)
        return simd_length(pa - ba * h) - mix(r1, r2, h)
    }

    @inline(__always) static func box(_ p: Vec3, _ half: Vec3, round r: Float) -> Float {
        let q = simd_abs(p) - half + Vec3(repeating: r)
        return simd_length(simd_max(q, Vec3(repeating: 0))) + min(max(q.x, max(q.y, q.z)), 0) - r
    }

    @inline(__always) static func ellipsoid(_ p: Vec3, _ r: Vec3) -> Float {
        let k = simd_length(p / r)
        return k * (k - 1) / max(simd_length(p / (r * r)), 1e-4)
    }

    /// Upright cylinder between two heights.
    @inline(__always) static func cylinder(_ p: Vec3, radius: Float, from: Float, to: Float, round r: Float) -> Float {
        let mid = (from + to) / 2
        let d = Vec2(simd_length(Vec2(p.x, p.z)) - radius + r, abs(p.y - mid) - (to - from) / 2 + r)
        return simd_length(simd_max(d, Vec2(repeating: 0))) + min(max(d.x, d.y), 0) - r
    }

    @inline(__always) static func join(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    @inline(__always) static func cut(_ a: Float, _ b: Float, _ k: Float) -> Float { -join(-a, b, k) }
}

enum SurfaceNets {
    /// Turns a distance field into a smooth mesh. Vertices are pulled onto the true surface and take the field's gradient as normal.
    static func mesh(low: Vec3, high: Vec3, cell fine: Float, accent: Float = 0, field: (Vec3) -> Float) -> MeshData {
        let cell = fine * MeshDetail.level.cell
        let n = SIMD3<Int>(Int(((high.x - low.x) / cell).rounded(.up)) + 1, Int(((high.y - low.y) / cell).rounded(.up)) + 1,
                           Int(((high.z - low.z) / cell).rounded(.up)) + 1)
        let sx = 1, sy = n.x, sz = n.x * n.y
        var values = [Float](repeating: 0, count: n.x * n.y * n.z)
        for z in 0..<n.z {
            for y in 0..<n.y {
                for x in 0..<n.x { values[z * sz + y * sy + x] = field(low + Vec3(Float(x), Float(y), Float(z)) * cell) }
            }
        }
        var mesh = MeshData()
        var index = [UInt32](repeating: .max, count: values.count)
        let corners: [(Int, Vec3)] = [(0, Vec3(0, 0, 0)), (sx, Vec3(1, 0, 0)), (sy, Vec3(0, 1, 0)), (sx + sy, Vec3(1, 1, 0)),
                                      (sz, Vec3(0, 0, 1)), (sx + sz, Vec3(1, 0, 1)), (sy + sz, Vec3(0, 1, 1)), (sx + sy + sz, Vec3(1, 1, 1))]
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]

        func gradient(_ p: Vec3) -> Vec3 {
            let h: Float = 0.0025
            return Vec3(field(p + Vec3(h, 0, 0)) - field(p - Vec3(h, 0, 0)),
                        field(p + Vec3(0, h, 0)) - field(p - Vec3(0, h, 0)),
                        field(p + Vec3(0, 0, h)) - field(p - Vec3(0, 0, h))) / (2 * h)
        }

        for z in 0..<n.z - 1 {
            for y in 0..<n.y - 1 {
                for x in 0..<n.x - 1 {
                    let base = z * sz + y * sy + x
                    var inside = 0
                    for corner in corners where values[base + corner.0] < 0 { inside += 1 }
                    if inside == 0 || inside == 8 { continue }
                    var sum = Vec3(repeating: 0), crossings: Float = 0
                    for (a, b) in edges {
                        let va = values[base + corners[a].0], vb = values[base + corners[b].0]
                        if (va < 0) == (vb < 0) { continue }
                        sum += corners[a].1 + (corners[b].1 - corners[a].1) * (va / (va - vb))
                        crossings += 1
                    }
                    var p = low + (Vec3(Float(x), Float(y), Float(z)) + sum / crossings) * cell
                    for _ in 0..<2 {
                        let g = gradient(p)
                        let step = field(p) / max(simd_length_squared(g), 0.05)
                        p -= simd_clamp(g * step, Vec3(repeating: -cell * 0.5), Vec3(repeating: cell * 0.5))
                    }
                    let g = gradient(p)
                    let normal = simd_length(g) > 1e-4 ? simd_normalize(g) : Vec3(0, 1, 0)
                    index[base] = UInt32(mesh.vertices.count)
                    mesh.vertices.append(MeshVertex(position: Vec4(p, accent), normal: Vec4(normal, 0)))
                }
            }
        }
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ flip: Bool) {
            let q = [index[a], index[b], index[c], index[d]]
            if q.contains(.max) { return }
            mesh.indices += flip ? [q[0], q[2], q[1], q[0], q[3], q[2]] : [q[0], q[1], q[2], q[0], q[2], q[3]]
        }
        for z in 1..<n.z - 1 {
            for y in 1..<n.y - 1 {
                for x in 1..<n.x - 1 {
                    let i = z * sz + y * sy + x
                    let here = values[i] < 0
                    if here != (values[i + sx] < 0) { quad(i - sy - sz, i - sz, i, i - sy, !here) }
                    if here != (values[i + sy] < 0) { quad(i - sx - sz, i - sx, i, i - sz, !here) }
                    if here != (values[i + sz] < 0) { quad(i - sx - sy, i - sy, i, i - sx, !here) }
                }
            }
        }
        return mesh
    }
}
