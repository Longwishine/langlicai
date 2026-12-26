import AppKit
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let appIconSet = root.appendingPathComponent("Sources/MacPortfolioDashboard/Resources/Assets.xcassets/AppIcon.appiconset")
let previewSet = root.appendingPathComponent("Sources/MacPortfolioDashboard/Resources/Assets.xcassets/AppIconPreview.imageset")
let sourcePath = root.appendingPathComponent("Sources/MacPortfolioDashboard/Resources/Assets.xcassets/app-icon-source.png")

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: red, green: green, blue: blue, alpha: alpha)
}

func roundedRect(_ rect: CGRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func drawGradient(_ colors: [NSColor], in path: NSBezierPath, angle: CGFloat) {
    NSGradient(colors: colors)!.draw(in: path, angle: angle)
}

func drawLine(points: [CGPoint], width: CGFloat, color: NSColor) {
    let path = NSBezierPath()
    path.move(to: points[0])
    for point in points.dropFirst() {
        path.line(to: point)
    }
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth = width
    color.setStroke()
    path.stroke()
}

func drawArrowHead(at tip: CGPoint, from previous: CGPoint, size: CGFloat, color: NSColor) {
    let angle = atan2(tip.y - previous.y, tip.x - previous.x)
    let left = CGPoint(
        x: tip.x - size * cos(angle - .pi / 6),
        y: tip.y - size * sin(angle - .pi / 6)
    )
    let right = CGPoint(
        x: tip.x - size * cos(angle + .pi / 6),
        y: tip.y - size * sin(angle + .pi / 6)
    )

    let path = NSBezierPath()
    path.move(to: tip)
    path.line(to: left)
    path.move(to: tip)
    path.line(to: right)
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth = size * 0.32
    color.setStroke()
    path.stroke()
}

func makeIcon(size: CGFloat) -> NSImage {
    let scale = size / 1024
    let image = NSImage(size: CGSize(width: size, height: size))
    image.lockFocus()
    defer { image.unlockFocus() }

    NSGraphicsContext.current?.imageInterpolation = .high
    NSColor.clear.setFill()
    CGRect(x: 0, y: 0, width: size, height: size).fill()

    func s(_ value: CGFloat) -> CGFloat { value * scale }

    let shadowRect = CGRect(x: s(112), y: s(86), width: s(800), height: s(800))
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = CGSize(width: 0, height: -s(34))
    shadow.shadowBlurRadius = s(52)
    shadow.shadowColor = color(0, 0.02, 0.08, 0.38)
    shadow.set()
    color(0.02, 0.04, 0.13).setFill()
    roundedRect(shadowRect, radius: s(184)).fill()
    NSGraphicsContext.restoreGraphicsState()

    let baseRect = CGRect(x: s(112), y: s(118), width: s(800), height: s(800))
    let base = roundedRect(baseRect, radius: s(184))
    drawGradient([
        color(0.02, 0.10, 0.28),
        color(0.02, 0.34, 0.92),
        color(0.00, 0.86, 0.86)
    ], in: base, angle: -42)

    NSGraphicsContext.saveGraphicsState()
    base.addClip()
    drawGradient([
        color(0.52, 0.25, 1.00, 0.58),
        color(0.00, 0.93, 0.78, 0.08)
    ], in: roundedRect(CGRect(x: s(104), y: s(608), width: s(824), height: s(310)), radius: s(184)), angle: 0)
    color(1, 1, 1, 0.09).setFill()
    roundedRect(CGRect(x: s(158), y: s(640), width: s(708), height: s(208)), radius: s(96)).fill()
    NSGraphicsContext.restoreGraphicsState()

    let walletRect = CGRect(x: s(214), y: s(244), width: s(596), height: s(466))
    let wallet = roundedRect(walletRect, radius: s(104))
    drawGradient([
        color(0.00, 0.58, 1.00),
        color(0.00, 0.25, 0.88)
    ], in: wallet, angle: -72)
    color(1, 1, 1, 0.20).setStroke()
    wallet.lineWidth = s(5)
    wallet.stroke()

    let clasp = roundedRect(CGRect(x: s(682), y: s(370), width: s(164), height: s(156)), radius: s(50))
    drawGradient([color(0.02, 0.06, 0.22), color(0.02, 0.14, 0.48)], in: clasp, angle: -20)
    color(0.16, 0.96, 0.95).setFill()
    NSBezierPath(ovalIn: CGRect(x: s(744), y: s(426), width: s(50), height: s(50))).fill()

    let barColor = color(0.62, 1.00, 1.00, 0.70)
    for (index, height) in [92, 142, 196].enumerated() {
        let x = s(356 + CGFloat(index) * 92)
        let rect = CGRect(x: x, y: s(284), width: s(48), height: s(CGFloat(height)))
        drawGradient([barColor.withAlphaComponent(0.88), color(0.16, 0.74, 1.00, 0.58)], in: roundedRect(rect, radius: s(20)), angle: 90)
    }

    let lineColor = color(0.91, 1.00, 1.00, 0.96)
    let linePoints = [
        CGPoint(x: s(300), y: s(392)),
        CGPoint(x: s(408), y: s(494)),
        CGPoint(x: s(484), y: s(428)),
        CGPoint(x: s(568), y: s(548)),
        CGPoint(x: s(644), y: s(492)),
        CGPoint(x: s(742), y: s(610))
    ]
    drawLine(points: linePoints, width: s(34), color: color(0.00, 0.80, 1.00, 0.22))
    drawLine(points: linePoints, width: s(22), color: lineColor)
    drawArrowHead(at: linePoints.last!, from: linePoints[linePoints.count - 2], size: s(86), color: lineColor)

    let coinSpecs: [(CGRect, [NSColor], CGFloat)] = [
        (CGRect(x: s(292), y: s(654), width: s(134), height: s(134)), [color(0.63, 0.31, 1.0), color(0.83, 0.50, 1.0)], s(36)),
        (CGRect(x: s(456), y: s(684), width: s(178), height: s(178)), [color(0.25, 1.00, 0.70), color(0.10, 0.80, 1.0)], s(44)),
        (CGRect(x: s(654), y: s(652), width: s(134), height: s(134)), [color(0.02, 0.82, 1.0), color(0.05, 0.35, 1.0)], s(34))
    ]

    for (rect, colors, hole) in coinSpecs {
        drawGradient(colors, in: NSBezierPath(ovalIn: rect), angle: -50)
        color(0.02, 0.07, 0.22, 0.90).setFill()
        let holeRect = CGRect(x: rect.midX - hole, y: rect.midY - hole, width: hole * 2, height: hole * 2)
        roundedRect(holeRect, radius: hole * 0.28).fill()
    }

    let highlight = roundedRect(baseRect.insetBy(dx: s(10), dy: s(10)), radius: s(174))
    color(1, 1, 1, 0.26).setStroke()
    highlight.lineWidth = s(3)
    highlight.stroke()

    return image
}

func writePNG(_ image: NSImage, to url: URL) throws {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGeneration", code: 1)
    }
    try data.write(to: url)
}

let outputs: [(String, CGFloat)] = [
    ("icon-20.png", 20),
    ("icon-29.png", 29),
    ("icon-40.png", 40),
    ("icon-58.png", 58),
    ("icon-60.png", 60),
    ("icon-76.png", 76),
    ("icon-80.png", 80),
    ("icon-87.png", 87),
    ("icon-120.png", 120),
    ("icon-152.png", 152),
    ("icon-167.png", 167),
    ("icon-180.png", 180),
    ("icon-1024.png", 1024)
]

try FileManager.default.createDirectory(at: appIconSet, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: previewSet, withIntermediateDirectories: true)

let master = makeIcon(size: 1024)
try writePNG(master, to: sourcePath)
try writePNG(master, to: previewSet.appendingPathComponent("app-icon-preview.png"))

for (filename, size) in outputs {
    try writePNG(makeIcon(size: size), to: appIconSet.appendingPathComponent(filename))
}

print("Generated macOS-style app icon set at \(appIconSet.path)")
