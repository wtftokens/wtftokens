import AppKit

@main struct Backdrop {
    static func main() throws {
        let image = NSImage(size: NSSize(width: 660, height: 496))
        for scale in [1, 2] {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 660 * scale, pixelsHigh: 496 * scale,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = image.size
            let graphics = NSGraphicsContext(bitmapImageRep: rep)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let c = graphics.cgContext
            c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            let header = NSRect(x: 0, y: 372, width: 660, height: 124)
            NSGradient(starting: .white, ending: NSColor(white: 0.91, alpha: 1))!
                .draw(in: NSRect(origin: .zero, size: image.size), angle: -90)
            NSGradient(colors: [.black, NSColor(white: 0.11, alpha: 1), NSColor(white: 0.26, alpha: 1)])!
                .draw(in: header, angle: 24)
            func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ white: CGFloat) {
                (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: weight),
                    .foregroundColor: NSColor(white: white, alpha: 1)])
            }
            c.saveGState()
            c.translateBy(x: 39, y: 456)
            c.scaleBy(x: 1, y: -1)
            c.addPath(Brand.mark(in: CGRect(x: 0, y: 0, width: 58, height: 43)))
            c.setFillColor(NSColor.white.cgColor)
            c.fillPath()
            c.restoreGState()
            text("Install wtftokens  ·  Beta 4", 121, 433, 26, .bold, 1)
            text("Drag the app to the Applications folder.", 122, 406, 15, .medium, 0.84)
            c.setStrokeColor(NSColor(white: 0.16, alpha: 1).cgColor)
            c.setLineWidth(3.5)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.move(to: CGPoint(x: 287, y: 277))
            c.addLine(to: CGPoint(x: 373, y: 277))
            c.move(to: CGPoint(x: 358, y: 292))
            c.addLine(to: CGPoint(x: 373, y: 277))
            c.addLine(to: CGPoint(x: 358, y: 262))
            c.strokePath()
            NSColor(white: 0.81, alpha: 1).setFill()
            NSRect(x: 38, y: 160, width: 584, height: 1).fill()
            text("Open wtftokens from Applications", 202, 107, 18, .bold, 0.08)
            text("Look for the W in your menu bar.", 202, 83, 14, .regular, 0.24)
            text("If Apple can’t verify the developer, read the Beta Guide", 202, 52, 14, .medium, 0.18)
            text("before opening this private build.", 202, 32, 14, .medium, 0.18)
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
            if scale == 1 {
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "target/installer.png"))
            }
        }
        try image.tiffRepresentation!.write(to: URL(fileURLWithPath: "target/install.tiff"))
    }
}
