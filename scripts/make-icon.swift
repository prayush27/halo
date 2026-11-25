// Renders Halo's 1024×1024 app icon master PNG with CoreGraphics.
// Usage: swift scripts/make-icon.swift <out.png>   (normally run via scripts/make-icon.sh)
//
// Concept: a glowing warm halo ring around a dark camera-lens dot, on a deep near-black squircle. No text.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let cs = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let S = CGFloat(size)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

/// Superellipse ("squircle") matching the macOS icon grid: 824pt body centered in 1024.
func squircle(_ rect: CGRect, n: CGFloat = 4.3) -> CGPath {
    let p = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2, cx = rect.midX, cy = rect.midY
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath()
    return p
}

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = squircle(body)

// 1. Drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: color(0, 0, 0, 0.45))
ctx.addPath(shape); ctx.setFillColor(color(0.03, 0.03, 0.04)); ctx.fillPath()
ctx.restoreGState()

// 2. Tile: deep near-black vertical gradient.
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [color(0.105, 0.105, 0.13), color(0.02, 0.02, 0.028)] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

let center = CGPoint(x: S / 2, y: S / 2)
// 3. Warm ambient bloom behind the ring.
let bloom = CGGradient(colorsSpace: cs, colors: [color(1, 0.72, 0.32, 0.30), color(1, 0.6, 0.25, 0.10), color(1, 0.6, 0.2, 0)] as CFArray,
                       locations: [0, 0.55, 1])!
ctx.drawRadialGradient(bloom, startCenter: center, startRadius: 150, endCenter: center, endRadius: 420, options: [])
ctx.restoreGState()

// 4. The halo ring: layered glow, then a crisp gradient-filled stroke.
let ringR: CGFloat = 236, ringW: CGFloat = 38
let ring = CGPath(ellipseIn: CGRect(x: center.x - ringR, y: center.y - ringR, width: 2 * ringR, height: 2 * ringR), transform: nil)
for (blur, alpha) in [(90.0, 0.55), (40.0, 0.7), (14.0, 0.8)] as [(CGFloat, CGFloat)] {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: blur, color: color(1, 0.70, 0.30, alpha))
    ctx.addPath(ring); ctx.setLineWidth(ringW); ctx.setStrokeColor(color(1, 0.78, 0.42, 0.9)); ctx.strokePath()
    ctx.restoreGState()
}
ctx.saveGState()
ctx.addPath(ring); ctx.setLineWidth(ringW); ctx.replacePathWithStrokedPath(); ctx.clip()
let ringGrad = CGGradient(colorsSpace: cs, colors: [color(1, 0.97, 0.88), color(1, 0.82, 0.48), color(0.98, 0.58, 0.22)] as CFArray,
                          locations: [0, 0.5, 1])!
ctx.drawLinearGradient(ringGrad, start: CGPoint(x: center.x - 120, y: center.y + ringR + ringW),
                       end: CGPoint(x: center.x + 120, y: center.y - ringR - ringW), options: [])
ctx.restoreGState()
// Thin bright inner edge for a "lit" look.
ctx.saveGState()
let innerR = ringR - ringW / 2 + 3
ctx.addEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: 2 * innerR, height: 2 * innerR))
ctx.setLineWidth(3); ctx.setStrokeColor(color(1, 0.98, 0.92, 0.55)); ctx.strokePath()
ctx.restoreGState()

// 5. Camera lens: dark glass with a barrel ring and a specular glint.
let lensR: CGFloat = 78
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 20, color: color(0, 0, 0, 0.8))
ctx.addEllipse(in: CGRect(x: center.x - lensR - 10, y: center.y - lensR - 10, width: 2 * lensR + 20, height: 2 * lensR + 20))
ctx.setFillColor(color(0.09, 0.09, 0.11)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: center.x - lensR, y: center.y - lensR, width: 2 * lensR, height: 2 * lensR)); ctx.clip()
let glass = CGGradient(colorsSpace: cs, colors: [color(0.16, 0.19, 0.30), color(0.04, 0.05, 0.09), color(0, 0, 0)] as CFArray,
                       locations: [0, 0.6, 1])!
ctx.drawRadialGradient(glass, startCenter: CGPoint(x: center.x - 28, y: center.y + 30), startRadius: 0,
                       endCenter: center, endRadius: lensR, options: [.drawsAfterEndLocation])
// Inner aperture.
ctx.addEllipse(in: CGRect(x: center.x - 30, y: center.y - 30, width: 60, height: 60))
ctx.setFillColor(color(0.01, 0.01, 0.02, 0.9)); ctx.fillPath()
// Warm reflection of the ring at the bottom of the glass.
let refl = CGGradient(colorsSpace: cs, colors: [color(1, 0.7, 0.3, 0.35), color(1, 0.7, 0.3, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(refl, startCenter: CGPoint(x: center.x + 16, y: center.y - 56), startRadius: 0,
                       endCenter: CGPoint(x: center.x + 16, y: center.y - 56), endRadius: 48, options: [])
ctx.restoreGState()
// Specular glint.
ctx.addEllipse(in: CGRect(x: center.x - 42, y: center.y + 16, width: 24, height: 18))
ctx.setFillColor(color(1, 1, 1, 0.75)); ctx.fillPath()
ctx.addEllipse(in: CGRect(x: center.x - 12, y: center.y + 36, width: 8, height: 6))
ctx.setFillColor(color(1, 1, 1, 0.4)); ctx.fillPath()

// 6. Hairline highlight along the tile edge (top brighter).
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
ctx.addPath(shape); ctx.setLineWidth(4); ctx.replacePathWithStrokedPath(); ctx.clip()
let edge = CGGradient(colorsSpace: cs, colors: [color(1, 1, 1, 0.18), color(1, 1, 1, 0.02)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(edge, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.restoreGState()

let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
CGImageDestinationFinalize(dest)
print("Wrote \(out)")
