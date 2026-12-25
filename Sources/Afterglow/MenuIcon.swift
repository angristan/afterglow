import AppKit

// Keep the status item the same width when the light rays appear.
@MainActor
enum MenuIcon {
    static let resting = draw(lit: false)
    static let glowing = draw(lit: true)

    private static func draw(lit: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let screen = NSBezierPath(roundedRect: NSRect(x: 4.75, y: 4.75, width: 14.5, height: 11),
                                      xRadius: 2, yRadius: 2)
            screen.lineWidth = 1.5
            screen.stroke()
            let lines = NSBezierPath()
            lines.lineWidth = 1.5
            lines.lineCapStyle = .round
            lines.move(to: NSPoint(x: 12, y: 4.5))
            lines.line(to: NSPoint(x: 12, y: 2))
            lines.move(to: NSPoint(x: 8.5, y: 2))
            lines.line(to: NSPoint(x: 15.5, y: 2))
            let sun = NSBezierPath()
            sun.appendArc(withCenter: NSPoint(x: 12, y: 5), radius: 4, startAngle: 0, endAngle: 180)
            if lit {
                sun.fill()
                for sign: CGFloat in [-1, 1] {
                    for dy: CGFloat in [-1, 0, 1] {
                        lines.move(to: NSPoint(x: 12 + sign * 9.5, y: 10 + dy * 3))
                        lines.line(to: NSPoint(x: 12 + sign * 11, y: 10 + dy * 4))
                    }
                }
            } else {
                sun.lineWidth = 1.5
                sun.stroke()
            }
            lines.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
