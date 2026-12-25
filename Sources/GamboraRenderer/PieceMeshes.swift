import Foundation
import GamboraCore
import simd

/// Procedural Staunton pieces. One unit is one board square; every piece stands on y = 0 and the knight faces +x.
enum PieceMeshes {
    /// Built once, in parallel, the first time any renderer needs them.
    static let all = make(.fine)
    static let middle = make(.middle)
    static let light = make(.light)

    private static func make(_ level: MeshDetail) -> [MeshData] {
        nonisolated(unsafe) var result = [MeshData](repeating: MeshData(), count: PieceKind.allCases.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: result.count) { i in
            let mesh = MeshDetail.$level.withValue(level) { build(PieceKind(rawValue: i)!) }
            lock.withLock { result[i] = mesh }
        }
        return result
    }

    /// Height and base radius, used for picking and labels.
    static func size(_ kind: PieceKind) -> (height: Float, radius: Float) {
        switch kind {
        case .pawn: return (0.90, 0.29)
        case .knight: return (1.20, 0.33)
        case .bishop: return (1.29, 0.32)
        case .rook: return (1.02, 0.34)
        case .queen: return (1.47, 0.35)
        case .king: return (1.70, 0.36)
        }
    }

    static func build(_ kind: PieceKind) -> MeshData {
        switch kind {
        case .pawn: return pawn()
        case .knight: return knight()
        case .bishop: return bishop()
        case .rook: return rook()
        case .queen: return queen()
        case .king: return king()
        }
    }

    /// Weighted foot with two mouldings, ending at the top of the second one.
    private static func foot(_ r: Float) -> Profile {
        var p = Profile(0, 0)
        p.line(r * 0.96, 0)
        p.curve(r, 0, r, 0.022, steps: 5)
        p.line(r, 0.062)
        p.curve(r, 0.098, r * 0.92, 0.102, steps: 8)
        p.accent = true
        p.line(r * 0.885, 0.104)
        p.curve(r * 0.885, 0.118, r * 0.87, 0.122, steps: 4)
        p.accent = false
        p.curve(r * 0.93, 0.165, r * 0.80, 0.196, steps: 12)
        p.line(r * 0.745, 0.202)
        return p
    }

    private static func pawn() -> MeshData {
        var p = foot(0.29)
        p.sweep(0.150, 0.215, 0.098, 0.330, 0.092, 0.500)
        p.accent = true
        p.ring(0.176, height: 0.044, to: 0.112)
        p.accent = false
        p.curve(0.100, 0.560, 0.097, 0.580, steps: 5)
        p.ball(centre: 0.730, radius: 0.168, steps: 26)
        return p.revolved()
    }

    private static func rook() -> MeshData {
        var p = foot(0.34)
        p.sweep(0.215, 0.215, 0.178, 0.330, 0.172, 0.600)
        p.accent = true
        p.ring(0.232, height: 0.040, to: 0.190)
        p.accent = false
        p.curve(0.196, 0.690, 0.250, 0.726, steps: 10)
        p.line(0.250, 0.760)
        p.line(0, 0.760)
        var mesh = p.revolved()
        // Turret with a bored centre and six battlements. Its narrow gaps need small cells even in the light mesh.
        let cell: Float = MeshDetail.level == .light ? 0.0064 : MeshDetail.level == .middle ? 0.0074 : 0.0085
        mesh.append(SurfaceNets.mesh(low: Vec3(-0.30, 0.70, -0.30), high: Vec3(0.30, 1.05, 0.30), cell: cell) { q in
            var d = Shape.cylinder(q, radius: 0.262, from: 0.735, to: 1.018, round: 0.014)
            d = Shape.cut(d, Shape.cylinder(q, radius: 0.182, from: 0.885, to: 1.2, round: 0.010), 0.012)
            let angle = atan2(q.z, q.x), sector = Float.pi / 3
            let local = angle - (angle / sector).rounded() * sector
            let radius = simd_length(Vec2(q.x, q.z))
            let slot = Vec3(radius * cos(local) - 0.26, q.y - 1.0, radius * sin(local))
            return Shape.cut(d, Shape.box(slot, Vec3(0.16, 0.088, 0.043), round: 0.008), 0.012)
        })
        return mesh
    }

    private static func bishop() -> MeshData {
        var p = foot(0.32)
        p.sweep(0.165, 0.215, 0.100, 0.370, 0.094, 0.640)
        p.accent = true
        p.ring(0.196, height: 0.042, to: 0.124)
        p.ring(0.150, height: 0.030, to: 0.098)
        p.accent = false
        p.line(0.092, 0.742)
        p.curve(0.094, 0.770, 0.110, 0.795, steps: 6)
        p.line(0, 0.795)
        var mesh = p.revolved()
        // Mitre with its slanted cut.
        let tilt = Mat4.rotation(-0.72, axis: Vec3(0, 0, 1))
        mesh.append(SurfaceNets.mesh(low: Vec3(-0.20, 0.72, -0.20), high: Vec3(0.20, 1.21, 0.20), cell: 0.0075) { q in
            // Pointed oval: an egg shape joined to a slim tip.
            var d = Shape.ellipsoid(q - Vec3(0, 0.945, 0), Vec3(0.152, 0.205, 0.152))
            d = Shape.join(d, Shape.stroke(q, Vec3(0, 1.08, 0), Vec3(0, 1.168, 0), 0.066, 0.022), 0.05)
            d = Shape.join(d, Shape.stroke(q, Vec3(0, 0.76, 0), Vec3(0, 0.86, 0), 0.09, 0.12), 0.05)
            let r = q - Vec3(0.092, 1.045, 0)
            let s = tilt.transpose * Vec4(r, 0)
            return Shape.cut(d, Shape.box(Vec3(s.x, s.y, s.z), Vec3(0.016, 0.115, 0.30), round: 0.004), 0.008)
        })
        var tip = Profile(0, 1.165)
        tip.accent = true
        tip.line(0.018, 1.168)
        tip.ball(centre: 1.232, radius: 0.052, steps: 18)
        mesh.append(tip.revolved(segments: 48))
        return mesh
    }

    private static func queen() -> MeshData {
        var p = foot(0.35)
        p.sweep(0.185, 0.215, 0.112, 0.420, 0.104, 0.800)
        p.accent = true
        p.ring(0.218, height: 0.044, to: 0.140)
        p.ring(0.168, height: 0.032, to: 0.112)
        p.accent = false
        p.sweep(0.104, 0.930, 0.120, 1.060, 0.206, 1.235)
        p.curve(0.216, 1.252, 0.206, 1.262, steps: 6)
        p.line(0.168, 1.262)
        p.curve(0.156, 1.330, 0.040, 1.372, steps: 14)
        p.accent = true
        p.line(0.022, 1.380)
        p.ball(centre: 1.420, radius: 0.046, steps: 16)
        var mesh = p.revolved()
        // Coronet: nine points that rise out of the rim, each with a pearl.
        mesh.append(SurfaceNets.mesh(low: Vec3(-0.27, 1.18, -0.27), high: Vec3(0.27, 1.37, 0.27), cell: 0.0075, accent: 1) { q in
            let angle = atan2(q.z, q.x), sector = 2 * Float.pi / 9
            let local = angle - (angle / sector).rounded() * sector
            let radius = simd_length(Vec2(q.x, q.z))
            let s = Vec3(radius * cos(local), q.y, radius * sin(local))
            let spike = Shape.stroke(s, Vec3(0.188, 1.225, 0), Vec3(0.208, 1.300, 0), 0.044, 0.017)
            return Shape.join(spike, Shape.sphere(s, Vec3(0.212, 1.322, 0), 0.027), 0.008)
        })
        return mesh
    }

    private static func king() -> MeshData {
        var p = foot(0.36)
        p.sweep(0.195, 0.215, 0.120, 0.430, 0.112, 0.860)
        p.accent = true
        p.ring(0.228, height: 0.046, to: 0.148)
        p.ring(0.176, height: 0.034, to: 0.122)
        p.accent = false
        p.sweep(0.116, 0.990, 0.128, 1.120, 0.200, 1.318)
        p.accent = true
        p.ring(0.214, height: 0.034, to: 0.190)
        p.accent = false
        p.curve(0.182, 1.420, 0.066, 1.446, steps: 14)
        p.accent = true
        p.ring(0.062, height: 0.028, to: 0.030)
        p.line(0, 1.476)
        var mesh = p.revolved()
        // Cross finial with flared arms.
        mesh.append(SurfaceNets.mesh(low: Vec3(-0.13, 1.44, -0.05), high: Vec3(0.13, 1.72, 0.05), cell: 0.006, accent: 1) { q in
            let c = Vec3(q.x, q.y - 1.588, q.z)
            let upright = Shape.box(c, Vec3(0.021 + 0.20 * c.y * c.y / 0.11, 0.112, 0.022), round: 0.007)
            let bar = Shape.box(c - Vec3(0, 0.012, 0), Vec3(0.090, 0.021 + 0.20 * c.x * c.x / 0.09, 0.022), round: 0.007)
            return Shape.join(upright, bar, 0.014) * 0.85
        })
        return mesh
    }

    // MARK: Knight

    private static func knight() -> MeshData {
        var p = foot(0.33)
        p.curve(0.226, 0.212, 0.222, 0.236, steps: 8)
        p.accent = true
        p.ring(0.240, height: 0.032, to: 0.205)
        p.accent = false
        p.line(0, 0.270)
        var mesh = p.revolved()

        // Crest line of the neck, from the forelock down to the withers. Each lock of the mane grows out of it.
        let crest: [Vec2] = [Vec2(0.040, 1.045), Vec2(-0.020, 1.052), Vec2(-0.070, 1.022), Vec2(-0.110, 0.970), Vec2(-0.140, 0.905), Vec2(-0.162, 0.835),
                             Vec2(-0.178, 0.760), Vec2(-0.188, 0.685), Vec2(-0.194, 0.610), Vec2(-0.194, 0.535)]
        let sweepBack: [Vec2] = [Vec2(0.108, 0.985), Vec2(-0.092, 1.040), Vec2(-0.150, 0.985), Vec2(-0.186, 0.915), Vec2(-0.211, 0.840), Vec2(-0.229, 0.762),
                                 Vec2(-0.241, 0.683), Vec2(-0.247, 0.604), Vec2(-0.246, 0.524), Vec2(-0.232, 0.445)]
        func at(_ v: Vec2, _ z: Float = 0) -> Vec3 { Vec3(v.x, v.y, z) }

        mesh.append(SurfaceNets.mesh(low: Vec3(-0.30, 0.22, -0.23), high: Vec3(0.36, 1.23, 0.23), cell: 0.0078) { q in
            // The head is narrower than it is long, so sideways distance counts for more towards the top.
            let slim = mix(1.0, 1.42, smoothstep(0.34, 0.80, q.y))
            let s = Vec3(q.x, q.y, q.z * slim), m = Vec3(q.x, q.y, abs(q.z) * slim), o = Vec3(q.x, q.y, abs(q.z))

            // Shoulders, chest and the arched neck.
            var d = Shape.cylinder(q, radius: 0.200, from: 0.240, to: 0.330, round: 0.03)
            d = Shape.join(d, Shape.stroke(s, Vec3(0.010, 0.360, 0), Vec3(-0.030, 0.560, 0), 0.186, 0.168), 0.08)
            d = Shape.join(d, Shape.sphere(s, Vec3(0.070, 0.480, 0), 0.142), 0.10)
            d = Shape.join(d, Shape.stroke(s, Vec3(-0.035, 0.560, 0), Vec3(-0.055, 0.780, 0), 0.160, 0.136), 0.06)
            d = Shape.join(d, Shape.stroke(s, Vec3(-0.055, 0.780, 0), Vec3(0.010, 0.945, 0), 0.126, 0.104), 0.06)

            // Skull, cheek and tapering muzzle.
            d = Shape.join(d, Shape.stroke(s, Vec3(0.020, 0.950, 0), Vec3(0.235, 0.765, 0), 0.106, 0.064), 0.03)
            d = Shape.join(d, Shape.sphere(m, Vec3(0.055, 0.865, 0.030), 0.098), 0.035)
            d = Shape.join(d, Shape.sphere(s, Vec3(0.258, 0.748, 0), 0.066), 0.03)
            d = Shape.join(d, Shape.stroke(s, Vec3(0.120, 0.770, 0), Vec3(0.228, 0.692, 0), 0.050, 0.036), 0.025)

            // Brow ridge, eye socket and eye.
            d = Shape.join(d, Shape.stroke(o, Vec3(0.040, 0.985, 0.058), Vec3(0.125, 0.930, 0.056), 0.022, 0.014), 0.025)
            d = Shape.cut(d, Shape.sphere(o, Vec3(0.098, 0.915, 0.083), 0.021), 0.016)
            d = min(d, Shape.sphere(o, Vec3(0.096, 0.914, 0.063), 0.0195))

            // Cheek line, nostril and mouth.
            d = Shape.cut(d, Shape.stroke(o, Vec3(0.150, 0.858, 0.088), Vec3(0.090, 0.768, 0.094), 0.012, 0.010), 0.022)
            d = Shape.cut(d, Shape.stroke(o, Vec3(0.296, 0.772, 0.036), Vec3(0.276, 0.758, 0.050), 0.013, 0.008), 0.010)
            d = Shape.cut(d, Shape.box(Vec3(q.x - 0.285, q.y - 0.716 + (q.x - 0.285) * 0.30, q.z), Vec3(0.085, 0.0065, 0.2), round: 0.003), 0.010)

            // Ears.
            var ear = Shape.stroke(o, Vec3(-0.004, 1.020, 0.046), Vec3(-0.022, 1.160, 0.062), 0.037, 0.008)
            ear = Shape.cut(ear, Shape.stroke(o, Vec3(0.036, 1.050, 0.056), Vec3(0.006, 1.140, 0.066), 0.020, 0.005), 0.010)
            d = Shape.join(d, ear, 0.022)

            // Mane.
            let thin = Vec3(q.x, q.y, q.z * 1.9)
            for i in 0..<crest.count { d = Shape.join(d, Shape.stroke(thin, at(crest[i]), at(sweepBack[i]), 0.056, 0.024), 0.016) }
            return d * 0.72
        })
        return mesh
    }

    // MARK: Board and marker parts

    /// Playing surface and frame as one bevelled slab with its top at y = 0.
    static func board(half: Float, thickness: Float) -> MeshData {
        var mesh = MeshData()
        let bevel: Float = 0.07
        // Rings of the cross-section from the top centre outward and down, each with its outward normal.
        let ring: [(inset: Float, y: Float, n: Vec2)] = (0...6).map { i in
            let a = Float(i) / 6 * .pi / 2
            return (bevel * (1 - sin(a)), -bevel * (1 - cos(a)), Vec2(sin(a), cos(a)))
        } + [(0, -thickness, Vec2(1, 0))]

        let top = UInt32(mesh.vertices.count)
        let flat = half - bevel
        for (x, z) in [(-flat, -flat), (flat, -flat), (flat, flat), (-flat, flat)] {
            mesh.vertices.append(MeshVertex(position: Vec4(x, 0, z, 0), normal: Vec4(0, 1, 0, 0)))
        }
        mesh.indices += [top, top + 2, top + 1, top, top + 3, top + 2]
        for side in 0..<4 {
            let turn = Float(side) * .pi / 2
            let c = cos(turn), s = sin(turn)
            func rotate(_ x: Float, _ z: Float) -> Vec2 { Vec2(c * x - s * z, s * x + c * z) }
            let base = UInt32(mesh.vertices.count)
            for r in ring {
                let reach = half - r.inset
                for end in [Float(-1), 1] {
                    let p = rotate(reach, end * reach), n = rotate(r.n.x, 0)
                    mesh.vertices.append(MeshVertex(position: Vec4(p.x, r.y, p.y, 0), normal: Vec4(n.x, r.n.y, n.y, 0)))
                }
            }
            for i in 0..<UInt32(ring.count - 1) {
                let a = base + i * 2
                mesh.indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
            }
        }
        return mesh
    }

    /// Unit capsule along +y, used for the dashes of the hint arc.
    static func dash() -> MeshData {
        var p = Profile(0, 0)
        p.curve(1, 0, 1, 0.18, steps: 8)
        p.line(1, 0.82)
        p.curve(1, 1, 0, 1, steps: 8)
        return p.revolved(segments: 16)
    }

    /// Cone along +y for the arrow at the end of the arc.
    static func arrow() -> MeshData {
        var p = Profile(0, 0)
        p.line(0.92, 0)
        p.curve(1, 0, 0.96, 0.08, steps: 5)
        p.line(0, 1)
        return p.revolved(segments: 28)
    }
}
