import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Puts the square iOS icon on the macOS grid: rounded square 824 of 1024 with a soft shadow.
let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1]), dst = URL(fileURLWithPath: args[2])
let isrc = CGImageSourceCreateWithURL(src as CFURL, nil)!
let icon = CGImageSourceCreateImageAtIndex(isrc, 0, nil)!
let S = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let r = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: r, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(colorSpace: cs, components: [0, 0, 0, 0.45])!)
ctx.addPath(path)
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.03, 0.035, 0.06, 1])!)
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(path)
ctx.clip()
ctx.draw(icon, in: r)
ctx.restoreGState()
ctx.addPath(path)
ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1, 1, 1, 0.12])!)
ctx.setLineWidth(3)
ctx.strokePath()
let out = CGImageDestinationCreateWithURL(dst as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
CGImageDestinationFinalize(out)
