import AppKit

/// Monochrome menu bar glyph: a clumsy-cute, child-drawn chubby cloud (歪歪小胖云).
/// Drawn with a slightly uneven crayon-like outline, gently dipping belly, wide-set
/// dot eyes, and a tiny crooked smile so it reads warmly at 18pt in both light and dark bars.
enum MenuBarIcon {
    static let image: NSImage = {
        // Wider than tall: matches the optical footprint of neighboring status icons
        // (~19pt × 13pt inside a 22×18pt canvas).
        let image = NSImage(size: canvas, flipped: false) { rect in
            draw(in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "WhyText"
        return image
    }()

    private struct StrokeSample {
        let point: NSPoint
        let width: CGFloat
    }

    private static let canvas = NSSize(width: 22, height: 18)

    /// Coordinates are authored on a 22×18 y-up grid and scaled uniformly to `rect`.
    private static func draw(in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }

        let scale = rect.height / canvas.height
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(NSColor.black.cgColor)

        // Five irregular, softly lopsided cloud bumps with a gently sagging belly.
        let s1 = sampleCubic(NSPoint(x: 5.2, y: 3.9), NSPoint(x: 1.5, y: 4.3), NSPoint(x: 1.6, y: 9.7), NSPoint(x: 5.1, y: 10.7), steps: 26)
        let s2 = sampleCubic(NSPoint(x: 5.1, y: 10.7), NSPoint(x: 5.1, y: 15.2), NSPoint(x: 11.1, y: 16.2), NSPoint(x: 13.4, y: 12.6), steps: 30)
        let s3 = sampleCubic(NSPoint(x: 13.4, y: 12.6), NSPoint(x: 16.0, y: 13.5), NSPoint(x: 19.6, y: 11.2), NSPoint(x: 18.8, y: 8.1), steps: 26)
        let s4 = sampleCubic(NSPoint(x: 18.8, y: 8.1), NSPoint(x: 20.4, y: 5.3), NSPoint(x: 17.4, y: 3.6), NSPoint(x: 13.4, y: 4.1), steps: 26)
        let s5 = sampleCubic(NSPoint(x: 13.4, y: 4.1), NSPoint(x: 10.4, y: 3.4), NSPoint(x: 7.7, y: 3.4), NSPoint(x: 5.2, y: 3.9), steps: 22)

        let contour = s1 + s2.dropFirst() + s3.dropFirst() + s4.dropFirst() + s5.dropFirst()
        let contourSamples: [StrokeSample] = contour.enumerated().map { index, point in
            let t = CGFloat(index) / CGFloat(max(1, contour.count - 1))
            // Subtle hand-pressed crayon width variation (1.33–1.59pt).
            let width = 1.46 + 0.09 * sin(t * .pi * 5.0 + 0.5) + 0.04 * cos(t * .pi * 9.0)
            return StrokeSample(point: point, width: width)
        }
        drawOrganicBrush(contourSamples, in: context)

        // Wide-set, slightly uneven dot eyes (ample spacing prevents dark-mode halation clog).
        context.fillEllipse(in: CGRect(x: 7.1, y: 7.8, width: 1.52, height: 1.64))
        context.fillEllipse(in: CGRect(x: 13.1, y: 7.55, width: 1.46, height: 1.52))

        // Tiny crooked happy smile tucked softly between the eyes.
        let smilePoints = sampleCubic(
            NSPoint(x: 9.75, y: 7.15),
            NSPoint(x: 10.35, y: 5.85),
            NSPoint(x: 11.6, y: 5.95),
            NSPoint(x: 12.15, y: 7.0),
            steps: 18
        )
        drawOrganicBrush(smilePoints.map { StrokeSample(point: $0, width: 1.05) }, in: context)
    }

    // MARK: - Geometry helpers

    private static func sampleCubic(_ p0: NSPoint, _ c1: NSPoint, _ c2: NSPoint, _ p1: NSPoint, steps: Int) -> [NSPoint] {
        (0...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps)
            let u = 1 - t
            let a = u * u * u
            let b = 3 * u * u * t
            let c = 3 * u * t * t
            let d = t * t * t
            return NSPoint(
                x: a * p0.x + b * c1.x + c * c2.x + d * p1.x,
                y: a * p0.y + b * c1.y + c * c2.y + d * p1.y
            )
        }
    }

    /// Stamps dense circles along the spline to render a smooth variable-width stroke
    /// with rounded caps and zero inner-offset artifacts on tight hand-drawn bends.
    private static func drawOrganicBrush(_ samples: [StrokeSample], in context: CGContext) {
        guard samples.count >= 2 else { return }
        for i in 0..<(samples.count - 1) {
            let a = samples[i]
            let b = samples[i + 1]
            let distance = hypot(b.point.x - a.point.x, b.point.y - a.point.y)
            let substeps = max(1, Int(ceil(distance / 0.1)))
            for s in 0...substeps {
                let t = CGFloat(s) / CGFloat(substeps)
                let x = a.point.x + (b.point.x - a.point.x) * t
                let y = a.point.y + (b.point.y - a.point.y) * t
                let width = a.width + (b.width - a.width) * t
                let radius = width / 2
                context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: width, height: width))
            }
        }
    }
}
