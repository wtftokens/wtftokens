import AppKit

enum Brand {
    // Top-left origin. The gap below the coin stays open at menu bar size.
    static func mark(in rect: CGRect) -> CGPath {
        let p = CGMutablePath()
        func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: CGPoint(x: x, y: y)) }
        func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) {
            p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: a, y: b))
        }
        p.move(to: CGPoint(x: 0, y: 10))
        line(21, 10)
        line(30, 49)
        line(42, 18)
        line(57, 18)
        line(68, 49)
        line(75, 28)
        line(95, 28)
        line(81, 67)
        curve(72, 74, 79, 74)
        line(65, 74)
        curve(57, 68, 59, 74)
        line(49, 46)
        line(40, 68)
        curve(32, 74, 38, 74)
        line(25, 74)
        curve(16, 67, 18, 74)
        p.closeSubpath()
        p.addEllipse(in: CGRect(x: 80, y: 0, width: 20, height: 20))
        var t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 100, y: rect.height / 74)
        return p.copy(using: &t)!
    }

    static func menuIcon(unread: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: unread ? 28 : 20, height: 18), flipped: true) { _ in
            let c = NSGraphicsContext.current!.cgContext
            c.addPath(mark(in: CGRect(x: 0, y: 1.5, width: 20, height: 15)))
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.fillPath()
            if unread { c.fillEllipse(in: CGRect(x: 23, y: 6.5, width: 5, height: 5)) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "wtftokens"
        return image
    }
}
