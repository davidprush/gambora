import AppKit
import GamboraCore
import GamboraRenderer

/// Draws the app icon: a sculpted ivory knight on a navy tile with a hint of the board.
enum IconMaker {
    static func run(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let renderer = try SceneRenderer()
        let knight = try renderer.portrait(Piece(.white, .knight), style: RenderStyle(), size: 1400, fills: true)
        for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
            let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
            try savePNG(draw(knight, size: points * scale), folder.appending(path: name))
        }
    }

    private static func draw(_ knight: CGImage, size: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let unit = CGFloat(size) / 1024
        let cg = context.cgContext
        cg.scaleBy(x: unit, y: unit)
        // Apple's icon grid: an 824 point tile inside 1024.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -12 * unit), blur: 28 * unit, color: CGColor(gray: 0, alpha: 0.35))
        cg.addPath(shape)
        cg.setFillColor(CGColor(srgbRed: 0.04, green: 0.08, blue: 0.17, alpha: 1))
        cg.fillPath()
        cg.restoreGState()
        cg.addPath(shape)
        cg.clip()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sky = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.13, green: 0.27, blue: 0.52, alpha: 1), CGColor(srgbRed: 0.03, green: 0.06, blue: 0.14, alpha: 1)] as CFArray, locations: [0, 1])!
        cg.drawRadialGradient(sky, startCenter: CGPoint(x: 470, y: 640), startRadius: 0, endCenter: CGPoint(x: 512, y: 500), endRadius: 640, options: .drawsAfterEndLocation)
        // Board squares running into the distance.
        let horizon: CGFloat = 330, bottom: CGFloat = 100
        for row in 0..<3 {
            for column in -5..<5 {
                func edge(_ r: Int) -> (y: CGFloat, spread: CGFloat) {
                    let t = pow(CGFloat(r) / 3, 1.5)
                    return (horizon - (horizon - bottom) * t, 120 + 110 * t)
                }
                let far = edge(row), near = edge(row + 1)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 512 + CGFloat(column) * far.spread, y: far.y))
                path.addLine(to: CGPoint(x: 512 + CGFloat(column + 1) * far.spread, y: far.y))
                path.addLine(to: CGPoint(x: 512 + CGFloat(column + 1) * near.spread, y: near.y))
                path.addLine(to: CGPoint(x: 512 + CGFloat(column) * near.spread, y: near.y))
                path.closeSubpath()
                cg.addPath(path)
                let light = (row + column + 10) % 2 == 0
                cg.setFillColor(light ? CGColor(srgbRed: 0.80, green: 0.66, blue: 0.47, alpha: 1) : CGColor(srgbRed: 0.17, green: 0.24, blue: 0.37, alpha: 1))
                cg.fillPath()
            }
        }
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 14 * unit, height: -10 * unit), blur: 46 * unit, color: CGColor(gray: 0, alpha: 0.55))
        cg.draw(knight, in: CGRect(x: 112, y: 66, width: 810, height: 810))
        cg.restoreGState()
        cg.addPath(CGPath(roundedRect: tile.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
        cg.setStrokeColor(CGColor(srgbRed: 0.95, green: 0.78, blue: 0.40, alpha: 0.55))
        cg.setLineWidth(6)
        cg.strokePath()
        return rep
    }
}
