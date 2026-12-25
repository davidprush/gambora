import simd

public typealias Vec2 = SIMD2<Float>
public typealias Vec3 = SIMD3<Float>
public typealias Vec4 = SIMD4<Float>
public typealias Mat4 = simd_float4x4

extension Mat4 {
    static func translation(_ t: Vec3) -> Mat4 {
        Mat4(columns: (Vec4(1, 0, 0, 0), Vec4(0, 1, 0, 0), Vec4(0, 0, 1, 0), Vec4(t, 1)))
    }

    static func scale(_ s: Vec3) -> Mat4 { Mat4(diagonal: Vec4(s, 1)) }
    static func rotation(_ angle: Float, axis: Vec3) -> Mat4 { Mat4(simd_quatf(angle: angle, axis: simd_normalize(axis))) }

    /// Right-handed perspective with Metal's 0...1 depth.
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
        let y = 1 / tan(fovY / 2), x = y / aspect, z = far / (near - far)
        return Mat4(columns: (Vec4(x, 0, 0, 0), Vec4(0, y, 0, 0), Vec4(0, 0, z, -1), Vec4(0, 0, z * near, 0)))
    }

    static func orthographic(halfWidth w: Float, halfHeight h: Float, near: Float, far: Float) -> Mat4 {
        Mat4(columns: (Vec4(1 / w, 0, 0, 0), Vec4(0, 1 / h, 0, 0), Vec4(0, 0, 1 / (near - far), 0), Vec4(0, 0, near / (near - far), 1)))
    }

    static func look(from eye: Vec3, to target: Vec3, up: Vec3) -> Mat4 {
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross(up, z)), y = simd_cross(z, x)
        return Mat4(columns: (Vec4(x.x, y.x, z.x, 0), Vec4(x.y, y.y, z.y, 0), Vec4(x.z, y.z, z.z, 0),
                              Vec4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
    }
}

@inline(__always) func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

@inline(__always) func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}
