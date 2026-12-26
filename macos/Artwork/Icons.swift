import AppKit

// Build native icon representations directly from the same curves used by the status item.
@main struct Icons {
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static func gray(_ value: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(gray: value, alpha: alpha)
    }

    static func gradient(_ c: CGContext, _ colors: [CGFloat], _ start: CGPoint, _ end: CGPoint) {
        let stops = colors.map { gray($0) }
        let g = CGGradient(colorsSpace: rgb, colors: stops as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    static func tile(_ c: CGContext, size: Int) {
        c.saveGState()
        defer { c.restoreGState() }
        let scale = CGFloat(size) / 1024
        c.scaleBy(x: scale, y: scale)
        let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                          cornerWidth: 190, cornerHeight: 190, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -scale * 14), blur: scale * 26, color: gray(0, 0.32))
        c.addPath(body)
        c.setFillColor(gray(0.04))
        c.fillPath()
        c.restoreGState()
        c.addPath(body)
        c.clip()
        gradient(c, [0.21, 0.095, 0.015, 0.08], CGPoint(x: 300, y: 100), CGPoint(x: 670, y: 924))
        let light = CGGradient(colorsSpace: rgb, colors: [gray(1, 0.2), gray(1, 0)] as CFArray, locations: nil)!
        c.drawRadialGradient(light, startCenter: CGPoint(x: 760, y: 80), startRadius: 0,
                             endCenter: CGPoint(x: 760, y: 80), endRadius: 480, options: [])
        c.saveGState()
        c.addPath(body)
        c.setLineWidth(13)
        c.replacePathWithStrokedPath()
        c.clip()
        gradient(c, [0.62, 0.24, 0.06, 0.23], CGPoint(x: 512, y: 100), CGPoint(x: 512, y: 924))
        c.restoreGState()

        let w = size <= 32 ? 644.0 : 610.0
        let r = CGRect(x: 512 - w / 2, y: 502 - w * 0.37, width: w, height: w * 0.74)
        let mark = Brand.mark(in: r)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -scale * 11), blur: scale * 15, color: gray(0, 0.65))
        c.addPath(mark)
        c.setFillColor(gray(0.97))
        c.fillPath()
        c.restoreGState()
        if size <= 32 { return }
        c.addPath(mark)
        c.clip()
        gradient(c, [1, 0.98, 0.82], CGPoint(x: 500, y: r.minY), CGPoint(x: 500, y: r.maxY))
        // Soft folds at the two turns of the ribbon.
        for (x, left) in [(30.0, 0.0), (68.0, 49.0)] {
            c.saveGState()
            c.translateBy(x: r.minX, y: r.minY)
            c.scaleBy(x: w/100, y: w/100)
            c.move(to: CGPoint(x: x, y: 49))
            c.addLine(to: CGPoint(x: x, y: 0))
            c.addLine(to: CGPoint(x: left, y: 0))
            c.addLine(to: CGPoint(x: left, y: 76))
            c.addLine(to: CGPoint(x: x+6, y: 76))
            c.closePath()
            c.clip()
            gradient(c, [1, 0.95, 0.69], CGPoint(x: x, y: 15), CGPoint(x: x-5, y: 72))
            c.restoreGState()
        }
    }

    static func png(_ path: String, _ width: Int, _ height: Int, draw: (CGContext) -> Void) throws {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        draw(c)
        let bitmap = NSBitmapImageRep(cgImage: c.makeImage()!)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }

    static func main() throws {
        for n in [16,32,128,256,512] {
            for scale in 1...2 {
                let suffix = scale == 1 ? "" : "@2x"
                try png("target/AppIcon.iconset/icon_\(n)x\(n)\(suffix).png", n*scale, n*scale) {
                    tile($0, size: n*scale)
                }
            }
        }
        try png("target/brand-preview.png", 720, 400) { c in
            for i in 0...1 {
                let x = CGFloat(i*360)
                c.setFillColor(gray(i == 0 ? 0.95 : 0.08))
                c.fill(CGRect(x: x, y: 0, width: 360, height: 400))
                c.saveGState()
                c.translateBy(x: x+20, y: 4)
                tile(c, size: 320)
                c.restoreGState()
                for s in [1,2,3] {
                    let width = CGFloat(s*20)
                    c.addPath(Brand.mark(in: CGRect(x: x+CGFloat(80*s)-width/2+20, y: 344-width*0.37, width: width, height: width*0.74)))
                    c.setFillColor(gray(CGFloat(i)))
                    c.fillPath()
                }
            }
        }
    }
}
