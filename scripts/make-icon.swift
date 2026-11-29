// Renders Halo's 1024×1024 app icon master PNG with CoreGraphics.
// Usage: swift scripts/make-icon.swift <out.png>   (normally run via scripts/make-icon.sh)
//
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

// Concept (v3, Black Glass): the notch hangs from the top of a graphite tile. Inside it, one word of the
// script is lit white; the words already said and still to come are dim bars. A red tally dot is the only colour.

// 1. Drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: color(0, 0, 0, 0.45))
ctx.addPath(shape); ctx.setFillColor(color(0.08, 0.08, 0.09)); ctx.fillPath()
ctx.restoreGState()

// 2. Tile: graphite, lighter at the top so the black notch reads as an object.
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [color(0.22, 0.22, 0.24), color(0.10, 0.10, 0.11)] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

// 3. The notch: black glass hanging from the top edge, continuous bottom corners, flared shoulders.
let nw: CGFloat = 500, nh: CGFloat = 330, r: CGFloat = 104, flare: CGFloat = 40
let nx = S / 2 - nw / 2, top = body.maxY + 2, bottom = top - 2 - nh
let notch = CGMutablePath()
notch.move(to: CGPoint(x: nx - flare, y: top))
notch.addQuadCurve(to: CGPoint(x: nx, y: top - flare), control: CGPoint(x: nx, y: top))
notch.addLine(to: CGPoint(x: nx, y: bottom + r))
notch.addCurve(to: CGPoint(x: nx + r, y: bottom), control1: CGPoint(x: nx, y: bottom + r * 0.35), control2: CGPoint(x: nx + r * 0.35, y: bottom))
notch.addLine(to: CGPoint(x: nx + nw - r, y: bottom))
notch.addCurve(to: CGPoint(x: nx + nw, y: bottom + r), control1: CGPoint(x: nx + nw - r * 0.35, y: bottom), control2: CGPoint(x: nx + nw, y: bottom + r * 0.35))
notch.addLine(to: CGPoint(x: nx + nw, y: top - flare))
notch.addQuadCurve(to: CGPoint(x: nx + nw + flare, y: top), control: CGPoint(x: nx + nw, y: top))
notch.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 48, color: color(0, 0, 0, 0.55))
ctx.addPath(notch); ctx.setFillColor(color(0, 0, 0)); ctx.fillPath()
ctx.restoreGState()

// 4. Words as bars: said (dim), now (lit, with bloom), ahead (half). Two lines.
func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ alpha: CGFloat, glow: Bool = false) {
    let h: CGFloat = 44
    let p = CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
    ctx.saveGState()
    if glow { ctx.setShadow(offset: .zero, blur: 36, color: color(1, 1, 1, 0.75)) }
    ctx.addPath(p); ctx.setFillColor(color(1, 1, 1, alpha)); ctx.fillPath()
    ctx.restoreGState()
}
let left = nx + 56
let line1 = bottom + 170, line2 = bottom + 80
bar(left, line1, 96, 0.26)
bar(left + 116, line1, 130, 1, glow: true)
bar(left + 266, line1, 122, 0.6)
bar(left, line2, 168, 0.6)
bar(left + 188, line2, 200, 0.6)

// 5. Tally: the only colour.
let tally = CGRect(x: nx + 58, y: top - 92, width: 28, height: 28)
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 18, color: color(1, 0.23, 0.18, 0.8))
ctx.addEllipse(in: tally); ctx.setFillColor(color(1, 0.23, 0.18)); ctx.fillPath()
ctx.restoreGState()
ctx.restoreGState()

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
