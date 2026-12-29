// Draws the FocusLens app icon and writes every size the asset catalog needs.
// Usage: swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit
import CoreGraphics

func draw(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: the artwork sits in a rounded square inset from the canvas.
    let inset = s * 0.098
    let body = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(shape)
    ctx.clip()
    let colors = [CGColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1), CGColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: body.maxY), end: CGPoint(x: body.midX, y: body.minY), options: [])

    let center = CGPoint(x: body.midX, y: body.midY)
    // Lens: concentric rings.
    for (r, alpha, width) in [(0.335, 0.20, 0.016), (0.255, 0.34, 0.020), (0.165, 0.55, 0.024)] {
        ctx.setStrokeColor(CGColor(red: 0.75, green: 0.82, blue: 0.95, alpha: alpha))
        ctx.setLineWidth(body.width * width)
        ctx.strokeEllipse(in: CGRect(x: center.x - body.width * r, y: center.y - body.width * r, width: body.width * r * 2, height: body.width * r * 2))
    }
    // A soft highlight in the glass.
    let glass = [CGColor(red: 0.35, green: 0.55, blue: 0.95, alpha: 0.55), CGColor(red: 0.10, green: 0.14, blue: 0.30, alpha: 0)] as CFArray
    let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glass, locations: [0, 1])!
    ctx.drawRadialGradient(radial, startCenter: CGPoint(x: center.x - body.width * 0.05, y: center.y + body.width * 0.06), startRadius: 0,
                           endCenter: center, endRadius: body.width * 0.165, options: [])
    // Focus brackets in the signature green.
    let half = body.width * 0.30, arm = body.width * 0.105
    ctx.setStrokeColor(CGColor(red: 0.30, green: 0.95, blue: 0.60, alpha: 1))
    ctx.setLineWidth(body.width * 0.040)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for (dx, dy) in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)] {
        let corner = CGPoint(x: center.x + CGFloat(dx) * half, y: center.y + CGFloat(dy) * half)
        ctx.move(to: CGPoint(x: corner.x - CGFloat(dx) * arm, y: corner.y))
        ctx.addLine(to: corner)
        ctx.addLine(to: CGPoint(x: corner.x, y: corner.y - CGFloat(dy) * arm))
        ctx.strokePath()
    }
    // Centre dot: the focus point.
    ctx.setFillColor(CGColor(red: 0.30, green: 0.95, blue: 0.60, alpha: 1))
    let dot = body.width * 0.032
    ctx.fillEllipse(in: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
var images: [[String: String]] = []
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try draw(size: points * scale).write(to: out.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("Contents.json"))
print("wrote \(images.count) icon sizes")
