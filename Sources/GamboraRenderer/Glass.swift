import CoreGraphics
import Foundation
import Metal
import simd

/// One piece of glass in front of the board: a rounded rectangle through which the board appears blurred.
/// The renderer draws it together with the board, so it is always in step with what is behind it.
public struct GlassPane: Equatable, Sendable {
    public var id: String
    /// In points of the view, from the top left corner.
    public var rect: CGRect
    public var radius: Double
    /// Standard deviation of the blur, in points.
    public var blur: Double
    /// Linear luminance the picture behind the glass may reach. Dark glass keeps it below, light glass above, so text stays readable.
    public var limit: Double
    public var isLight: Bool
    /// From 0 for no glass to 1.
    public var strength = 1.0

    public init(id: String, rect: CGRect, radius: Double = 12, blur: Double, limit: Double = 1, isLight: Bool = false, strength: Double = 1) {
        self.id = id
        self.rect = rect
        self.radius = radius
        self.blur = blur
        self.limit = limit
        self.isLight = isLight
        self.strength = strength
    }

    /// Between two states of the same pane.
    public func mixed(_ to: GlassPane, _ share: Double) -> GlassPane {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
        var pane = to
        pane.rect = CGRect(x: mix(rect.minX, to.rect.minX), y: mix(rect.minY, to.rect.minY), width: mix(rect.width, to.rect.width), height: mix(rect.height, to.rect.height))
        pane.strength = mix(strength, to.strength)
        return pane
    }
}

/// Copies the finished board to the screen and lays the glass over it. It is used only when there is glass.
final class GlassStage {
    private struct Pane {
        var rect: Vec4
        var look: Vec4
        var more: Vec4
    }

    private struct Targets {
        let sharp: MTLTexture
        /// A quarter of the size, with every smaller level below it.
        let soft: MTLTexture
    }

    private static let levels = 6
    private static let limit = 24
    private let device: MTLDevice
    private let copyPipeline: MTLRenderPipelineState
    private let shrinkPipeline: MTLRenderPipelineState
    private let panePipeline: MTLRenderPipelineState
    /// Both layouts keep their textures, so changing between them allocates nothing.
    private var kept: [Targets] = []

    init(device: MTLDevice) throws {
        self.device = device
        let library = try device.makeLibrary(source: GlassStage.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, blend: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let target = d.colorAttachments[0]!
            target.pixelFormat = SceneRenderer.colorFormat
            if blend {
                target.isBlendingEnabled = true
                target.sourceRGBBlendFactor = .one
                target.destinationRGBBlendFactor = .oneMinusSourceAlpha
                target.sourceAlphaBlendFactor = .one
                target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        copyPipeline = try pipeline("wholeVertex", "copyFragment")
        shrinkPipeline = try pipeline("wholeVertex", "shrinkFragment")
        panePipeline = try pipeline("paneVertex", "paneFragment", blend: true)
    }

    private func targets(_ width: Int, _ height: Int) throws -> Targets {
        if let index = kept.firstIndex(where: { $0.sharp.width == width && $0.sharp.height == height }) {
            let found = kept.remove(at: index)
            kept.append(found)
            return found
        }
        func texture(_ width: Int, _ height: Int, levels: Int) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: SceneRenderer.colorFormat, width: max(1, width), height: max(1, height), mipmapped: levels > 1)
            if levels > 1 { d.mipmapLevelCount = min(levels, d.mipmapLevelCount) }
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let texture = device.makeTexture(descriptor: d) else { throw SceneRenderer.Failure.noTexture }
            return texture
        }
        let made = Targets(sharp: try texture(width, height, levels: 1), soft: try texture(width / 4, height / 4, levels: GlassStage.levels))
        kept.append(made)
        if kept.count > 2 { kept.removeFirst() }
        return made
    }

    /// Where the board is drawn before the glass goes over it.
    func canvas(width: Int, height: Int) throws -> MTLTexture { try targets(width, height).sharp }

    func encode(_ panes: [GlassPane], scale: Double, into output: MTLTexture, buffer: MTLCommandBuffer) throws {
        let targets = try targets(output.width, output.height)
        func pass(_ texture: MTLTexture, _ body: (MTLRenderCommandEncoder) -> Void) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = texture
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            guard let encoder = buffer.makeRenderCommandEncoder(descriptor: d) else { return }
            encoder.setFragmentTexture(targets.sharp, index: 0)
            encoder.setFragmentTexture(targets.soft, index: 1)
            body(encoder)
            encoder.endEncoding()
        }
        if panes.contains(where: { $0.blur > 0 }) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = targets.soft
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            if let encoder = buffer.makeRenderCommandEncoder(descriptor: d) {
                encoder.setRenderPipelineState(shrinkPipeline)
                encoder.setFragmentTexture(targets.sharp, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
            if targets.soft.mipmapLevelCount > 1, let blit = buffer.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: targets.soft)
                blit.endEncoding()
            }
        }
        let items = panes.suffix(GlassStage.limit).map { pane in
            Pane(rect: Vec4(Float(pane.rect.minX * scale), Float(pane.rect.minY * scale), Float(pane.rect.width * scale), Float(pane.rect.height * scale)),
                 look: Vec4(Float(pane.radius * scale), Float(pane.blur * scale), Float(pane.limit), pane.isLight ? 1 : 0),
                 more: Vec4(Float(pane.strength), Float(pane.isLight ? 0.20 : 0.36), Float(22 * scale), 0))
        }
        pass(output) { encoder in
            encoder.setRenderPipelineState(copyPipeline)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            guard !items.isEmpty else { return }
            var size = SIMD2(Float(output.width), Float(output.height))
            encoder.setRenderPipelineState(panePipeline)
            encoder.setVertexBytes(items, length: MemoryLayout<Pane>.stride * items.count, index: 0)
            encoder.setFragmentBytes(items, length: MemoryLayout<Pane>.stride * items.count, index: 0)
            encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            encoder.setFragmentBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: items.count)
        }
    }

    private static let source = """
#include <metal_stdlib>
using namespace metal;

struct Pane {
    float4 rect;            // left, top, width and height in pixels
    float4 look;            // corner radius, blur, luminance limit, 1 for light glass
    float4 more;            // strength, shadow strength, shadow reach
};

struct WholeOut { float4 position [[position]]; };
struct PaneOut {
    float4 position [[position]];
    uint index [[flat]];
};

vertex WholeOut wholeVertex(uint v [[vertex_id]]) {
    WholeOut out;
    out.position = float4(v == 1 ? 3.0 : -1.0, v == 2 ? 3.0 : -1.0, 0.0, 1.0);
    return out;
}

fragment float4 copyFragment(WholeOut in [[stage_in]], texture2d<float> sharp [[texture(0)]]) {
    return float4(sharp.read(uint2(in.position.xy)).rgb, 1.0);
}

// Mean of the four by four pixels under each new one.
fragment float4 shrinkFragment(WholeOut in [[stage_in]], texture2d<float> sharp [[texture(0)]]) {
    constexpr sampler smooth(coord::pixel, filter::linear, address::clamp_to_edge);
    float2 p = in.position.xy * 4.0;
    return (sharp.sample(smooth, p + float2(-1, -1)) + sharp.sample(smooth, p + float2(1, -1))
          + sharp.sample(smooth, p + float2(-1, 1)) + sharp.sample(smooth, p + float2(1, 1))) * 0.25;
}

vertex PaneOut paneVertex(uint v [[vertex_id]], uint i [[instance_id]], constant Pane *panes [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
    float reach = panes[i].more.z;
    float2 p = panes[i].rect.xy - reach + float2(v & 1, v >> 1) * (panes[i].rect.zw + reach * 2.0);
    PaneOut out;
    out.position = float4(p.x / size.x * 2.0 - 1.0, 1.0 - p.y / size.y * 2.0, 0.0, 1.0);
    out.index = i;
    return out;
}

// Cubic B-spline reading of one level, which looks like a true Gaussian blur of about 0.65 texels.
static float3 spline(texture2d<float> soft, float2 uv, float step) {
    constexpr sampler smooth(coord::normalized, filter::linear, mip_filter::nearest, address::clamp_to_edge);
    float2 size = float2(soft.get_width(uint(step)), soft.get_height(uint(step)));
    float2 p = uv * size - 0.5, i = floor(p), f = p - i, g = 1.0 - f;
    float2 w0 = g * g * g / 6.0, w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
    float2 w3 = f * f * f / 6.0, w2 = 1.0 - w0 - w1 - w3;
    float2 a = w0 + w1, b = w2 + w3;
    float2 low = (i - 0.5 + w1 / a) / size, high = (i + 1.5 + w3 / b) / size;
    return soft.sample(smooth, low, level(step)).rgb * a.x * a.y + soft.sample(smooth, float2(high.x, low.y), level(step)).rgb * b.x * a.y
         + soft.sample(smooth, float2(low.x, high.y), level(step)).rgb * a.x * b.y + soft.sample(smooth, high, level(step)).rgb * b.x * b.y;
}

static float roundedBox(float2 p, float2 extent, float radius) {
    float2 q = abs(p) - extent + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

fragment float4 paneFragment(PaneOut in [[stage_in]], constant Pane *panes [[buffer(0)]], constant float2 &size [[buffer(1)]],
                             texture2d<float> sharp [[texture(0)]], texture2d<float> soft [[texture(1)]]) {
    constant Pane &pane = panes[in.index];
    float2 extent = pane.rect.zw * 0.5, at = in.position.xy - pane.rect.xy - extent;
    float radius = min(pane.look.x, min(extent.x, extent.y));
    float edge = roundedBox(at, extent, radius);
    float inside = saturate(0.5 - edge);
    float fall = saturate(1.0 - roundedBox(at - float2(0.0, pane.more.z * 0.25), extent, radius) / (pane.more.z * 0.75));
    float shadow = (1.0 - inside) * fall * fall * pane.more.y;
    float3 color = 0.0;
    if (inside > 0.0) {
        float2 uv = in.position.xy / size;
        color = sharp.read(uint2(in.position.xy)).rgb;
        float sigma = pane.look.y;
        if (sigma > 0.0) {
            float last = float(soft.get_num_mip_levels() - 1);
            float level = log2(max(sigma, 0.01) / 2.6);
            float3 blurred = spline(soft, uv, clamp(floor(level), 0.0, last));
            if (level > 0.0) blurred = mix(blurred, spline(soft, uv, clamp(floor(level) + 1.0, 0.0, last)), saturate(fract(level)));
            color = mix(color, blurred, saturate(sigma / 2.6));
        }
        float light = dot(color, float3(0.2126, 0.7152, 0.0722));
        if (pane.look.w > 0.5) {
            if (light < pane.look.z) color = mix(color, float3(1.0), (pane.look.z - light) / max(1.0 - light, 0.001));
        } else if (light > pane.look.z) {
            color *= pane.look.z / light;
        }
    }
    return float4(color * inside, max(inside, shadow)) * pane.more.x;
}
"""
}
