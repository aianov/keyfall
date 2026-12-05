import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Draws the app icon: notes falling onto glowing keys.
let S = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
// flip to top-left origin
ctx.translateBy(x: 0, y: CGFloat(S)); ctx.scaleBy(x: 1, y: -1)

let bg = CGGradient(colorsSpace: cs, colors: [c(0.06, 0.09, 0.14), c(0.03, 0.035, 0.06)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: S), options: [])
let glow = CGGradient(colorsSpace: cs, colors: [c(0.22, 0.85, 0.77, 0.35), c(0.22, 0.85, 0.77, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 700), startRadius: 0, endCenter: CGPoint(x: 512, y: 700), endRadius: 520, options: [])

let keyTop: CGFloat = 690
let whites = 7
let ww: CGFloat = 1024 / CGFloat(whites)
let teal = (0.22, 0.85, 0.77), orange = (1.0, 0.62, 0.26)
// falling bars: (white index offset, top, bottom, color, black?)
let bars: [(CGFloat, CGFloat, CGFloat, (Double, Double, Double))] = [
    (1, 120, 470, teal), (2, 300, 690, teal), (4, 40, 330, orange), (5, 380, 690, orange), (3, 200, 520, teal),
]
for (i, top, bottom, col) in bars {
    let r = CGRect(x: i * ww + 18, y: top, width: ww - 36, height: bottom - top - 10)
    let path = CGPath(roundedRect: r, cornerWidth: 34, cornerHeight: 34, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 50, color: c(col.0, col.1, col.2, 0.8))
    ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: cs, colors: [c(col.0, col.1, col.2, 0.55), c(min(1, col.0 + 0.35), min(1, col.1 + 0.15), min(1, col.2 + 0.2), 1)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [])
    ctx.restoreGState()
    ctx.addPath(path); ctx.setStrokeColor(c(1, 1, 1, 0.35)); ctx.setLineWidth(4); ctx.strokePath()
}
// keys
for i in 0..<whites {
    let r = CGRect(x: CGFloat(i) * ww + 6, y: keyTop, width: ww - 12, height: 1024 - keyTop + 40)
    let lit = i == 2 || i == 5
    let path = CGPath(roundedRect: r, cornerWidth: 26, cornerHeight: 26, transform: nil)
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let col = i == 2 ? teal : orange
    let g = lit ? CGGradient(colorsSpace: cs, colors: [c(col.0, col.1, col.2), c(1, 1, 1)] as CFArray, locations: [0, 1])!
                : CGGradient(colorsSpace: cs, colors: [c(0.78, 0.8, 0.84), c(0.97, 0.97, 0.98)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: keyTop), end: CGPoint(x: 0, y: 1024), options: [])
    ctx.restoreGState()
}
for i in [1, 2, 4, 5, 6] {
    let bw = ww * 0.56
    let r = CGRect(x: CGFloat(i) * ww - bw / 2, y: keyTop - 4, width: bw, height: 190)
    let path = CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: cs, colors: [c(0.08, 0.09, 0.12), c(0.2, 0.21, 0.25)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [])
    ctx.restoreGState()
}
// hit line
ctx.setFillColor(c(0.22, 0.85, 0.77, 0.9)); ctx.fill(CGRect(x: 0, y: keyTop - 10, width: 1024, height: 8))

let img = ctx.makeImage()!
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dst = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dst, img, nil)
CGImageDestinationFinalize(dst)
