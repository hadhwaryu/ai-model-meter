// Regenerate with swift Assets/Icon.swift build/Meter.iconset
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 190, yRadius: 190)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32,
                      color: NSColor.black.withAlphaComponent(0.32).cgColor)
        NSColor.black.setFill()
        tile.fill()
        ctx.restoreGState()
        NSGradient(starting: NSColor(srgbRed: 0.045, green: 0.08, blue: 0.15, alpha: 1),
                   ending: NSColor(srgbRed: 0.12, green: 0.27, blue: 0.34, alpha: 1))!
            .draw(in: tile, angle: 75)
        ctx.setLineCap(.round)
        ctx.setLineWidth(pixels < 64 ? 90 : 74)
        func gauge(_ end: CGFloat, _ color: NSColor) {
            ctx.setStrokeColor(color.cgColor)
            ctx.addArc(center: CGPoint(x: 512, y: 494), radius: 292,
                       startAngle: 222 * .pi / 180, endAngle: end * .pi / 180, clockwise: true)
            ctx.strokePath()
        }
        gauge(-42, NSColor.white.withAlphaComponent(0.17))
        gauge(25, NSColor(srgbRed: 0.26, green: 0.95, blue: 0.75, alpha: 1))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(66)
        for (x, y) in [(400, 432), (512, 520), (624, 608)] {
            ctx.move(to: CGPoint(x: x, y: 332))
            ctx.addLine(to: CGPoint(x: x, y: y))
            ctx.strokePath()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
