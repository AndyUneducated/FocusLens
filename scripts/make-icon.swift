// Draws the FocusLens app icon, a detailed camera lens with a blue and violet coating, and writes
// every size the asset catalog needs. The engraving describes a 24-70mm F2.8 lens; no camera
// maker's logo is used.
// Usage: swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset
import AppKit
import CoreGraphics
let sp = CGColorSpaceCreateDeviceRGB()
func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient { CGGradient(colorsSpace: sp, colors: cols as CFArray, locations: locs)! }
func circle(_ ce: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: ce.x - r, y: ce.y - r, width: r * 2, height: r * 2) }

struct Coating { var name: String; var stops: [CGColor]; var flare: CGColor; var accent: CGColor }
/// Blue-dominant coating with violet bands.
let coating = Coating(name: "P1", stops: [c(0.62, 0.80, 1.00), c(0.16, 0.42, 0.98), c(0.52, 0.22, 0.92), c(0.12, 0.26, 0.85), c(0.40, 0.12, 0.70), c(0.05, 0.03, 0.18)],
                      flare: c(0.78, 0.50, 1.0), accent: c(0.30, 0.95, 0.60))

/// Linear gradient across a ring, for a brushed-metal look lit from the upper left.
func metalRing(_ ctx: CGContext, _ ce: CGPoint, outer: CGFloat, inner: CGFloat, _ cols: [CGColor], _ locs: [CGFloat]? = nil, angle: CGFloat = .pi * 0.75) {
    ctx.saveGState()
    let p = CGMutablePath(); p.addEllipse(in: circle(ce, outer)); p.addEllipse(in: circle(ce, inner))
    ctx.addPath(p); ctx.clip(using: .evenOdd)
    let d = CGPoint(x: cos(angle) * outer, y: sin(angle) * outer)
    ctx.drawLinearGradient(grad(cols, locs), start: CGPoint(x: ce.x + d.x, y: ce.y + d.y), end: CGPoint(x: ce.x - d.x, y: ce.y - d.y), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}
func arcText(_ ctx: CGContext, _ text: String, _ ce: CGPoint, radius: CGFloat, centerAngle: CGFloat, size: CGFloat, color: NSColor, tracking: CGFloat) {
    let font = NSFont.systemFont(ofSize: size, weight: .semibold)
    let chars = Array(text).map { NSAttributedString(string: String($0), attributes: [.font: font, .foregroundColor: color]) }
    let widths = chars.map { $0.size().width + tracking }
    let total = widths.reduce(0, +)
    var angle = centerAngle + total / radius / 2
    for (i, ch) in chars.enumerated() {
        let a = angle - widths[i] / radius / 2
        ctx.saveGState()
        ctx.translateBy(x: ce.x + cos(a) * radius, y: ce.y + sin(a) * radius)
        ctx.rotate(by: a - .pi / 2)
        ch.draw(at: CGPoint(x: -ch.size().width / 2, y: -size * 0.36))
        ctx.restoreGState()
        angle -= widths[i] / radius
    }
}

func drawLens(_ ctx: CGContext, _ s: CGFloat, _ k: Coating) {
    let inset = s * 0.098; let b = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2); let w = b.width
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: b, cornerWidth: w * 0.225, cornerHeight: w * 0.225, transform: nil)); ctx.clip()
    ctx.drawLinearGradient(grad([c(0.26, 0.27, 0.31), c(0.11, 0.115, 0.14), c(0.045, 0.047, 0.06)], [0, 0.55, 1]), start: CGPoint(x: b.midX, y: b.maxY), end: CGPoint(x: b.midX, y: b.minY), options: [])
    let ce = CGPoint(x: b.midX, y: b.midY)

    // Contact shadow under the barrel.
    ctx.setShadow(offset: CGSize(width: 0, height: -w * 0.030), blur: w * 0.07, color: c(0, 0, 0, 0.75))
    ctx.setFillColor(c(0.05, 0.05, 0.06)); ctx.fillEllipse(in: circle(ce, w * 0.455)); ctx.setShadow(offset: .zero, blur: 0, color: nil)

    // 1. Outer barrel: dark anodised metal with a bright bevel.
    metalRing(ctx, ce, outer: w * 0.455, inner: w * 0.425, [c(0.62, 0.64, 0.68), c(0.20, 0.21, 0.24), c(0.07, 0.07, 0.09), c(0.30, 0.31, 0.35)], [0, 0.3, 0.7, 1])
    metalRing(ctx, ce, outer: w * 0.425, inner: w * 0.335, [c(0.20, 0.205, 0.23), c(0.105, 0.108, 0.125), c(0.06, 0.062, 0.075), c(0.13, 0.133, 0.15)], [0, 0.35, 0.75, 1])
    // Knurled grip: fine ribs around the outer barrel, lit from the upper left.
    do {
        let n = 180, r0 = w * 0.428, r1 = w * 0.452
        for i in 0..<n {
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            let lit = max(0, cos(a - .pi * 0.75))
            ctx.setStrokeColor(c(1, 1, 1, 0.05 + 0.30 * Double(lit * lit)))
            ctx.setLineWidth(w * 0.0030)
            ctx.move(to: CGPoint(x: ce.x + cos(a) * r0, y: ce.y + sin(a) * r0)); ctx.addLine(to: CGPoint(x: ce.x + cos(a) * r1, y: ce.y + sin(a) * r1)); ctx.strokePath()
            let a2 = a + .pi / CGFloat(n)
            ctx.setStrokeColor(c(0, 0, 0, 0.45)); ctx.setLineWidth(w * 0.0022)
            ctx.move(to: CGPoint(x: ce.x + cos(a2) * r0, y: ce.y + sin(a2) * r0)); ctx.addLine(to: CGPoint(x: ce.x + cos(a2) * r1, y: ce.y + sin(a2) * r1)); ctx.strokePath()
        }
        ctx.setStrokeColor(c(0, 0, 0, 0.6)); ctx.setLineWidth(w * 0.003); ctx.strokeEllipse(in: circle(ce, r0))
    }
    // Fine concentric machining lines on the name ring.
    for i in 0..<10 { ctx.setStrokeColor(c(1, 1, 1, i % 2 == 0 ? 0.045 : 0.02)); ctx.setLineWidth(w * 0.0013); ctx.strokeEllipse(in: circle(ce, w * (0.340 + Double(i) * 0.0088))) }
    // Engraved markings.
    let ink = NSColor(white: 0.92, alpha: 0.95)
    let soft = NSColor(white: 0.78, alpha: 0.85)
    arcText(ctx, "FOCUSLENS", ce, radius: w * 0.378, centerAngle: .pi * 0.72, size: w * 0.034, color: ink, tracking: w * 0.011)
    arcText(ctx, "FE 2.8/24-70 GM II", ce, radius: w * 0.378, centerAngle: .pi * 0.06, size: w * 0.030, color: ink, tracking: w * 0.006)
    arcText(ctx, "ø82", ce, radius: w * 0.378, centerAngle: -.pi * 0.36, size: w * 0.026, color: soft, tracking: w * 0.005)
    arcText(ctx, "0.21m/0.69ft–0.3m/0.99ft", ce, radius: w * 0.378, centerAngle: -.pi * 0.70, size: w * 0.021, color: NSColor(white: 0.66, alpha: 0.75), tracking: w * 0.003)
    // A small green index dot, the app's accent.
    ctx.setFillColor(k.accent); ctx.fillEllipse(in: circle(CGPoint(x: ce.x + cos(.pi * 0.44) * w * 0.378, y: ce.y + sin(.pi * 0.44) * w * 0.378), w * 0.010))

    // 2. Filter thread: a stack of thin ridges.
    for i in 0..<8 {
        let r0 = w * (0.335 - Double(i) * 0.0065)
        metalRing(ctx, ce, outer: r0, inner: r0 - w * 0.0065, i % 2 == 0 ? [c(0.34, 0.35, 0.39), c(0.05, 0.05, 0.06), c(0.16, 0.165, 0.19)] : [c(0.10, 0.10, 0.12), c(0.02, 0.02, 0.03), c(0.07, 0.07, 0.085)], nil)
    }
    // 3. Inner baffle, matte black with a faint lit edge.
    metalRing(ctx, ce, outer: w * 0.283, inner: w * 0.243, [c(0.13, 0.135, 0.15), c(0.03, 0.03, 0.04), c(0.015, 0.015, 0.02), c(0.07, 0.07, 0.085)], [0, 0.3, 0.7, 1])
    ctx.setStrokeColor(c(1, 1, 1, 0.16)); ctx.setLineWidth(w * 0.003); ctx.strokeEllipse(in: circle(ce, w * 0.2435))
    // Retaining ring catching the coating colour.
    metalRing(ctx, ce, outer: w * 0.243, inner: w * 0.232, [k.stops[0].copy(alpha: 0.9)!, k.stops[2], k.stops[3], k.flare.copy(alpha: 0.8)!], [0, 0.4, 0.7, 1])

    // 4. Front element with multi-coating.
    let R = w * 0.232
    ctx.saveGState(); ctx.addEllipse(in: circle(ce, R)); ctx.clip()
    ctx.setFillColor(c(0.02, 0.02, 0.04)); ctx.fill(b)
    let hot = CGPoint(x: ce.x - R * 0.42, y: ce.y + R * 0.46)
    ctx.drawRadialGradient(grad(k.stops, [0, 0.16, 0.36, 0.56, 0.78, 1]), startCenter: hot, startRadius: 0, endCenter: ce, endRadius: R * 1.08, options: [.drawsAfterEndLocation])
    // Opposite-side secondary bloom (light bouncing between elements).
    let far = CGPoint(x: ce.x + R * 0.46, y: ce.y - R * 0.44)
    ctx.setBlendMode(.screen)
    ctx.drawRadialGradient(grad([k.flare.copy(alpha: 0.75)!, k.flare.copy(alpha: 0.18)!, k.flare.copy(alpha: 0)!], [0, 0.45, 1]), startCenter: far, startRadius: 0, endCenter: far, endRadius: R * 0.62, options: [])
    ctx.setBlendMode(.normal)
    // Depth: darker towards the centre, as you look down the barrel.
    ctx.drawRadialGradient(grad([c(0, 0, 0.03, 0.92), c(0, 0, 0.03, 0.55), c(0, 0, 0, 0)], [0, 0.42, 1]), startCenter: ce, startRadius: 0, endCenter: ce, endRadius: R * 0.80, options: [])
    // Inner element rings.
    // Ghost reflections of the inner elements, alternating blue and violet.
    for (i, (r, wd)) in [(0.90, 0.030), (0.66, 0.022), (0.48, 0.018), (0.32, 0.014)].enumerated() {
        let col = i % 2 == 0 ? c(0.35, 0.60, 1.0, 0.55) : c(0.70, 0.40, 1.0, 0.55)
        ctx.setStrokeColor(col); ctx.setLineWidth(R * wd); ctx.setLineCap(.round)
        let start = 0.55 + Double(i) * 0.5
        ctx.addArc(center: ce, radius: R * r, startAngle: start, endAngle: start + 1.5, clockwise: false); ctx.strokePath()
        ctx.setStrokeColor(col.copy(alpha: 0.28)!)
        ctx.addArc(center: ce, radius: R * r, startAngle: start + 3.2, endAngle: start + 4.3, clockwise: false); ctx.strokePath()
    }
    for (r, a) in [(0.82, 0.16), (0.74, 0.20), (0.56, 0.16), (0.40, 0.22), (0.30, 0.14)] {
        ctx.setStrokeColor(c(0.75, 0.85, 1, a)); ctx.setLineWidth(w * 0.004); ctx.strokeEllipse(in: circle(ce, R * r))
    }
    // Aperture: an eleven-bladed opening deep inside, as on the 24-70 GM II.
    let ap = CGMutablePath(); let ar = R * 0.22
    for i in 0..<11 { let a = CGFloat(i) / 11 * 2 * .pi + 0.3; let p = CGPoint(x: ce.x + cos(a) * ar, y: ce.y + sin(a) * ar); if i == 0 { ap.move(to: p) } else { ap.addLine(to: p) } }
    ap.closeSubpath()
    ctx.addPath(ap); ctx.setFillColor(c(0.0, 0.0, 0.015)); ctx.fillPath()
    ctx.addPath(ap); ctx.setStrokeColor(c(0.6, 0.75, 1, 0.30)); ctx.setLineWidth(w * 0.003); ctx.strokePath()
    for i in 0..<11 {
        let a = CGFloat(i) / 11 * 2 * .pi + 0.3
        ctx.move(to: CGPoint(x: ce.x + cos(a) * ar, y: ce.y + sin(a) * ar)); ctx.addLine(to: CGPoint(x: ce.x + cos(a + 0.95) * R * 0.40, y: ce.y + sin(a + 0.95) * R * 0.40))
        ctx.setStrokeColor(c(0.6, 0.75, 1, 0.10)); ctx.setLineWidth(w * 0.0025); ctx.strokePath()
    }
    // Window reflection: two curved panes, upper left.
    ctx.setBlendMode(.screen)
    for (a0, a1, r0, r1, alpha) in [(1.72, 2.30, 0.50, 0.86, 0.42), (2.36, 2.72, 0.50, 0.86, 0.30)] {
        let p = CGMutablePath()
        p.addArc(center: ce, radius: R * r1, startAngle: a0, endAngle: a1, clockwise: false)
        p.addArc(center: ce, radius: R * r0, startAngle: a1, endAngle: a0, clockwise: true); p.closeSubpath()
        ctx.saveGState(); ctx.addPath(p); ctx.clip()
        ctx.drawRadialGradient(grad([c(1, 1, 1, alpha), c(0.8, 1, 0.9, alpha * 0.25)]), startCenter: ce, startRadius: R * r1, endCenter: ce, endRadius: R * r0, options: [])
        ctx.restoreGState()
    }
    // Small hot specular and its ghost.
    ctx.drawRadialGradient(grad([c(1, 1, 1, 0.95), k.flare.copy(alpha: 0.6)!, k.flare.copy(alpha: 0)!], [0, 0.3, 1]), startCenter: CGPoint(x: ce.x + R * 0.36, y: ce.y - R * 0.38), startRadius: 0, endCenter: CGPoint(x: ce.x + R * 0.36, y: ce.y - R * 0.38), endRadius: R * 0.17, options: [])
    ctx.drawRadialGradient(grad([c(1, 1, 1, 0.5), c(1, 1, 1, 0)]), startCenter: CGPoint(x: ce.x - R * 0.12, y: ce.y + R * 0.10), startRadius: 0, endCenter: CGPoint(x: ce.x - R * 0.12, y: ce.y + R * 0.10), endRadius: R * 0.06, options: [])
    ctx.setBlendMode(.normal)
    // Glass edge: thin bright crescent top-left, dark crescent bottom-right.
    ctx.setLineWidth(w * 0.006)
    ctx.setStrokeColor(c(1, 1, 1, 0.38)); ctx.addArc(center: ce, radius: R - w * 0.004, startAngle: 1.5, endAngle: 3.2, clockwise: false); ctx.strokePath()
    ctx.setStrokeColor(c(0, 0, 0, 0.5)); ctx.addArc(center: ce, radius: R - w * 0.004, startAngle: -1.6, endAngle: 0.1, clockwise: false); ctx.strokePath()
    ctx.restoreGState()

    // Rim light on the barrel's upper-left edge.
    ctx.setLineWidth(w * 0.005); ctx.setLineCap(.round)
    ctx.setStrokeColor(c(1, 1, 1, 0.55)); ctx.addArc(center: ce, radius: w * 0.452, startAngle: 1.75, endAngle: 2.85, clockwise: false); ctx.strokePath()
    ctx.restoreGState()
}

func render(_ size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: sp, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    drawLens(ctx, CGFloat(size), coating)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
var images: [[String: String]] = []
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try render(points * scale).write(to: out.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("Contents.json"))
print("wrote \(images.count) icon sizes")
