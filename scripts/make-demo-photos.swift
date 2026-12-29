// Generates synthetic demo photos with full EXIF, for README screenshots and for trying the app
// without real photos. Each scene has a sharp subject, a defocused background, a blown-out sun
// and crushed foreground shadows, so every analysis overlay has something to show.
//
// Usage: swift scripts/make-demo-photos.swift <output-folder>
import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct RNG { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) } }

let W = 6000, H = 4000
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ci = CIContext(options: [.workingColorSpace: space])

func makeContext() -> CGContext {
    CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

struct Scene {
    var name: String
    var skyTop: (Double, Double, Double), skyBottom: (Double, Double, Double)
    var sunX: Double, sunY: Double
    var subjectX: Double
    var seed: UInt64
    var date: String, shutter: Double, fNumber: Double, iso: Int, focal: Double, program: Int
}

func background(_ scene: Scene) -> CGImage {
    let ctx = makeContext()
    var rng = RNG(s: scene.seed)
    let sky = CGGradient(colorsSpace: space, colors: [color(scene.skyTop.0, scene.skyTop.1, scene.skyTop.2), color(scene.skyBottom.0, scene.skyBottom.1, scene.skyBottom.2)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: Int(Double(H) * 0.30)), options: [.drawsAfterEndLocation])
    // Sun with a glow that clips to white.
    let sun = CGPoint(x: Double(W) * scene.sunX, y: Double(H) * scene.sunY)
    let glow = CGGradient(colorsSpace: space, colors: [color(1, 1, 1, 1), color(1, 1, 0.9, 1), color(1, 0.8, 0.5, 0)] as CFArray, locations: [0, 0.22, 1])!
    ctx.drawRadialGradient(glow, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: Double(W) * 0.16, options: [])
    // Layered ridges with texture.
    for layer in 0..<4 {
        let base = Double(H) * (0.52 - Double(layer) * 0.07)
        let shade = 0.30 - Double(layer) * 0.06
        ctx.setFillColor(color(shade * 0.75, shade * 0.85, shade * 1.25))
        ctx.move(to: CGPoint(x: 0, y: 0))
        var x = 0.0
        ctx.addLine(to: CGPoint(x: 0, y: base))
        while x <= Double(W) {
            let y = base + sin(x / (380 + Double(layer) * 170) + Double(layer) * 1.7) * 150 + (rng.next() - 0.5) * 70
            ctx.addLine(to: CGPoint(x: x, y: y))
            x += 40
        }
        ctx.addLine(to: CGPoint(x: Double(W), y: 0))
        ctx.closePath()
        ctx.fillPath()
        // Trees: short vertical strokes along the ridge.
        ctx.setStrokeColor(color(shade * 0.45, shade * 0.6, shade * 0.7))
        for _ in 0..<1400 {
            let tx = rng.next() * Double(W), ty = base - 260 + rng.next() * 300
            ctx.setLineWidth(2 + rng.next() * 5)
            ctx.move(to: CGPoint(x: tx, y: ty))
            ctx.addLine(to: CGPoint(x: tx + (rng.next() - 0.5) * 12, y: ty + 30 + rng.next() * 70))
            ctx.strokePath()
        }
    }
    return ctx.makeImage()!
}

func blurred(_ image: CGImage, sigma: Double) -> CGImage {
    let input = CIImage(cgImage: image)
    let out = input.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: input.extent)
    return ci.createCGImage(out, from: input.extent, format: .RGBA8, colorSpace: space)!
}

/// Returns the finished picture and the subject's bounding box in top-left pixel coordinates.
func render(_ scene: Scene) -> (CGImage, CGRect) {
    let ctx = makeContext()
    var rng = RNG(s: scene.seed &+ 77)
    ctx.draw(blurred(background(scene), sigma: 9), in: CGRect(x: 0, y: 0, width: W, height: H))

    // Foreground meadow: fine blades, darkening to pure black at the bottom edge.
    for _ in 0..<26000 {
        let x = rng.next() * Double(W), y = rng.next() * Double(H) * 0.30
        let depth = y / (Double(H) * 0.30)
        let v = 0.02 + depth * 0.22 + rng.next() * 0.06
        ctx.setStrokeColor(color(v * 0.55, v * 0.95, v * 0.45))
        ctx.setLineWidth(1.2 + rng.next() * 1.6)
        ctx.move(to: CGPoint(x: x, y: y))
        ctx.addLine(to: CGPoint(x: x + (rng.next() - 0.5) * 26, y: y + 30 + rng.next() * 90))
        ctx.strokePath()
    }
    let fade = CGGradient(colorsSpace: space, colors: [color(0, 0, 0, 1), color(0, 0, 0, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: Double(H) * 0.20), options: [])

    // Subject: a lighthouse with brickwork fine enough to need pixel-level sharpness.
    let cx = Double(W) * scene.subjectX, baseY = Double(H) * 0.20, height = Double(H) * 0.50
    let bottomW = 520.0, topW = 330.0
    func halfWidth(_ t: Double) -> Double { (bottomW + (topW - bottomW) * t) / 2 }
    let rows = 62
    for r in 0..<rows {
        let t0 = Double(r) / Double(rows), t1 = Double(r + 1) / Double(rows)
        let y0 = baseY + height * t0, y1 = baseY + height * t1
        let band = (r / 8) % 2 == 0
        let bricks = 14
        for b in 0..<bricks {
            let offset = r % 2 == 0 ? 0.0 : 0.5
            let u0 = (Double(b) + offset) / Double(bricks), u1 = (Double(b) + offset + 1) / Double(bricks)
            let hw0 = halfWidth(t0)
            let x0 = cx - hw0 + min(1, u0) * hw0 * 2, x1 = cx - hw0 + min(1, u1) * hw0 * 2
            let tone = (band ? 0.86 : 0.62) + (rng.next() - 0.5) * 0.10
            // Light falls from the sun side.
            let lit = 0.72 + 0.28 * (scene.sunX > scene.subjectX ? (u0) : (1 - u0))
            ctx.setFillColor(band ? color(tone * lit, tone * lit * 0.97, tone * lit * 0.92) : color(tone * lit, tone * lit * 0.32, tone * lit * 0.26))
            ctx.fill(CGRect(x: x0 + 2, y: y0 + 2, width: max(1, x1 - x0 - 4), height: y1 - y0 - 4))
        }
    }
    // Lantern room and roof.
    let topY = baseY + height
    ctx.setFillColor(color(0.10, 0.11, 0.13))
    ctx.fill(CGRect(x: cx - 230, y: topY, width: 460, height: 34))
    ctx.setFillColor(color(0.98, 0.93, 0.62))
    ctx.fill(CGRect(x: cx - 150, y: topY + 34, width: 300, height: 190))
    ctx.setStrokeColor(color(0.10, 0.11, 0.13))
    ctx.setLineWidth(9)
    for i in 0...6 {
        let x = cx - 150 + Double(i) * 50
        ctx.move(to: CGPoint(x: x, y: topY + 34)); ctx.addLine(to: CGPoint(x: x, y: topY + 224)); ctx.strokePath()
    }
    ctx.setFillColor(color(0.55, 0.10, 0.10))
    ctx.move(to: CGPoint(x: cx - 200, y: topY + 224)); ctx.addLine(to: CGPoint(x: cx + 200, y: topY + 224)); ctx.addLine(to: CGPoint(x: cx, y: topY + 400)); ctx.closePath(); ctx.fillPath()

    // A little sensor grain over everything.
    let image = ctx.makeImage()!
    var px = [UInt8](repeating: 0, count: W * H * 4)
    px.withUnsafeMutableBytes { raw in
        let c = CGContext(data: raw.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
    }
    var noise = RNG(s: scene.seed &+ 991)
    var i = 0
    while i < px.count {
        let n = Int((noise.next() - 0.5) * 5)
        for k in 0..<3 where px[i + k] > 3 && px[i + k] < 252 { px[i + k] = UInt8(max(0, min(255, Int(px[i + k]) + n))) }
        i += 4
    }
    let provider = CGDataProvider(data: Data(px) as CFData)!
    let final = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: space,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                        shouldInterpolate: true, intent: .defaultIntent)!
    // Subject box in top-left coordinates: the upper tower, where the focus frame goes.
    let box = CGRect(x: cx - 170, y: Double(H) - (baseY + height * 0.78), width: 340, height: height * 0.30)
    return (final, box)
}

let scenes = [
    Scene(name: "DEMO_0001", skyTop: (0.10, 0.16, 0.42), skyBottom: (0.98, 0.62, 0.30), sunX: 0.70, sunY: 0.60, subjectX: 0.30, seed: 11,
          date: "2026:06:14 20:21:07", shutter: 1.0 / 200, fNumber: 2.8, iso: 100, focal: 85, program: 3),
    Scene(name: "DEMO_0002", skyTop: (0.22, 0.42, 0.78), skyBottom: (0.86, 0.90, 0.98), sunX: 0.24, sunY: 0.78, subjectX: 0.64, seed: 23,
          date: "2026:06:15 09:05:42", shutter: 1.0 / 1250, fNumber: 4, iso: 200, focal: 50, program: 1),
    Scene(name: "DEMO_0003", skyTop: (0.04, 0.05, 0.14), skyBottom: (0.55, 0.22, 0.38), sunX: 0.52, sunY: 0.56, subjectX: 0.22, seed: 37,
          date: "2026:06:15 21:48:30", shutter: 1.0 / 30, fNumber: 1.8, iso: 1600, focal: 35, program: 2),
]

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "demo-photos")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for scene in scenes {
    let (image, box) = render(scene)
    let url = out.appendingPathComponent(scene.name + ".HEIC")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)!
    let exif: [CFString: Any] = [
        kCGImagePropertyExifDateTimeOriginal: scene.date,
        kCGImagePropertyExifOffsetTimeOriginal: "-07:00",
        kCGImagePropertyExifSubsecTimeOriginal: "250",
        kCGImagePropertyExifExposureTime: scene.shutter,
        kCGImagePropertyExifFNumber: scene.fNumber,
        kCGImagePropertyExifISOSpeedRatings: [scene.iso],
        kCGImagePropertyExifFocalLength: scene.focal,
        kCGImagePropertyExifFocalLenIn35mmFilm: Int(scene.focal),
        kCGImagePropertyExifExposureProgram: scene.program,
        kCGImagePropertyExifExposureBiasValue: -0.3,
        kCGImagePropertyExifMeteringMode: 5,
        kCGImagePropertyExifLensModel: "Demo \(Int(scene.focal))mm F1.8",
        kCGImagePropertyExifPixelXDimension: W,
        kCGImagePropertyExifPixelYDimension: H,
        kCGImagePropertyExifSubjectArea: [Int(box.midX), Int(box.midY), Int(box.width), Int(box.height)],
    ]
    // A public landmark, so the Location section has something to show.
    let gps: [CFString: Any] = [
        kCGImagePropertyGPSLatitude: 37.8199, kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 122.4783, kCGImagePropertyGPSLongitudeRef: "W",
        kCGImagePropertyGPSAltitude: 67.0, kCGImagePropertyGPSAltitudeRef: 0, kCGImagePropertyGPSImgDirection: 312.0,
    ]
    let props: [CFString: Any] = [
        kCGImageDestinationLossyCompressionQuality: 0.92,
        kCGImagePropertyExifDictionary: exif,
        kCGImagePropertyGPSDictionary: gps,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "FocusLens", kCGImagePropertyTIFFModel: "Demo Camera", kCGImagePropertyTIFFSoftware: "make-demo-photos"],
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(url.path)") }
    print("wrote \(url.lastPathComponent)")
}
