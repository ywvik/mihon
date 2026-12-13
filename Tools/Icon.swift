import AppKit

let logo = NSImage(contentsOfFile: ".github/assets/logo.png")!
for pointSize in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let size = pointSize * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(size) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let base = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
                                xRadius: 186, yRadius: 186)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowOffset = NSSize(width: 0, height: -13)
        shadow.shadowBlurRadius = 23
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        base.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: .white, ending: NSColor(red: 0.78, green: 0.89, blue: 1, alpha: 1))!
            .draw(in: base, angle: -90)
        logo.draw(in: NSRect(x: 212, y: 212, width: 600, height: 600))
        let suffix = scale == 2 ? "@2x" : ""
        let file = ".build/Mihon.iconset/icon_\(pointSize)x\(pointSize)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
    }
}
