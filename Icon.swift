import AppKit

// Two concentric weekly gauges, rendered at each macOS icon size.
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        let ratio = CGFloat(pixels) / 1024
        context.scaleBy(x: ratio, y: ratio)
        let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 189, yRadius: 189)
        NSGradient(starting: NSColor(red: 0.055, green: 0.08, blue: 0.14, alpha: 1),
                   ending: NSColor(red: 0.18, green: 0.22, blue: 0.29, alpha: 1))!.draw(in: tile, angle: 78)
        func stroke(radius: CGFloat, degrees: CGFloat, color: NSColor) {
            let path = NSBezierPath()
            path.appendArc(withCenter: NSPoint(x: 512, y: 512), radius: radius,
                           startAngle: 90, endAngle: 90 - degrees, clockwise: true)
            path.lineWidth = 86
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        for radius: CGFloat in [270, 143] {
            stroke(radius: radius, degrees: 360, color: .white.withAlphaComponent(0.12))
        }
        stroke(radius: 270, degrees: 290, color: NSColor(red: 0.22, green: 0.90, blue: 0.77, alpha: 1))
        stroke(radius: 143, degrees: 152, color: NSColor(red: 1, green: 0.54, blue: 0.34, alpha: 1))
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(file))
    }
}
