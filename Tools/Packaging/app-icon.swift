import AppKit

let fullBleed = CommandLine.arguments.contains("--ios")
let arguments = CommandLine.arguments.filter { $0 != "--ios" }
let iconset = URL(fileURLWithPath: arguments[1])
let label = arguments.count > 2
    ? arguments[2].uppercased()
    : ""
let amber = NSColor(srgbRed: 1, green: 178.0 / 255, blue: 46.0 / 255, alpha: 1)
let ink = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.10, alpha: 1)

/// Draws the Farstick mark, the same shape as `FarstickMark` in DesignSystem, in a square of the given side.
func drawMark(in square: NSRect) {
    let side = square.width
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: square.minX + x * side, y: square.minY + (1 - y) * side)
    }
    func arc(_ centre: NSPoint, _ radius: CGFloat, from: CGFloat, to: CGFloat, _ colour: NSColor) {
        let path = NSBezierPath()
        path.appendArc(withCenter: centre, radius: radius * side, startAngle: from, endAngle: to, clockwise: false)
        path.lineWidth = 0.06 * side
        path.lineCapStyle = .round
        colour.setStroke()
        path.stroke()
    }
    let base = point(0.41, 0.59)
    let cap = point(0.50, 0.50)
    arc(base, 0.33, from: 98, to: 352, .white)
    arc(cap, 0.335, from: 14, to: 76, amber)
    arc(cap, 0.455, from: 14, to: 76, amber)
    let radius = 0.205 * side
    let disc = NSRect(x: cap.x - radius, y: cap.y - radius, width: radius * 2, height: radius * 2)
    amber.setFill()
    NSBezierPath(ovalIn: disc).fill()
    let groove = NSBezierPath(ovalIn: disc.insetBy(dx: radius * 0.34, dy: radius * 0.34))
    groove.lineWidth = 0.022 * side
    ink.withAlphaComponent(0.45).setStroke()
    groove.stroke()
}

func drawIcon(in canvas: CGFloat) {
    let unit = canvas / 1024
    let body = fullBleed
        ? NSRect(x: 0, y: 0, width: canvas, height: canvas)
        : NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let radius = fullBleed
        ? 0
        : 185 * unit
    let shape = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
    NSGradient(
        starting: NSColor(srgbRed: 0.10, green: 0.145, blue: 0.19, alpha: 1),
        ending: ink
    )?.draw(in: shape, angle: -90)

    let markSide = (fullBleed ? 700 : label.isEmpty ? 610 : 480) * unit
    drawMark(in: NSRect(
        x: (canvas - markSide) / 2,
        y: label.isEmpty ? (canvas - markSide) / 2 : 380 * unit,
        width: markSide,
        height: markSide
    ))

    guard !label.isEmpty else {
        return
    }
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 104 * unit, weight: .heavy),
        .foregroundColor: ink,
        .kern: 6 * unit,
    ]
    let text = NSAttributedString(string: label, attributes: attributes)
    let textSize = text.size()
    let pill = NSRect(
        x: (canvas - textSize.width - 112 * unit) / 2,
        y: 200 * unit,
        width: textSize.width + 112 * unit,
        height: 156 * unit
    )
    amber.setFill()
    NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
    text.draw(at: NSPoint(x: pill.midX - textSize.width / 2, y: pill.midY - textSize.height / 2))
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let renders: [(points: Double, scale: Int)] = fullBleed
    ? [(60, 2), (60, 3), (76, 2), (83.5, 2), (1024, 1)]
    : [16, 32, 128, 256, 512].flatMap { points in
        [(Double(points), 1), (Double(points), 2)]
    }
for render in renders {
    let points = render.points
    let scale = render.scale
    do {
        let pixels = Int(points * Double(scale))
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            exit(1)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        drawIcon(in: CGFloat(pixels))
        NSGraphicsContext.restoreGraphicsState()
        let size = points == points.rounded()
            ? String(Int(points))
            : String(points)
        let name = fullBleed
            ? "AppIcon\(size)x\(size)@\(scale)x.png"
            : scale == 1
            ? "icon_\(size)x\(size).png"
            : "icon_\(size)x\(size)@2x.png"
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            exit(1)
        }
        try data.write(to: iconset.appendingPathComponent(name))
    }
}
