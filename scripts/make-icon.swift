// Renders the Redshot app icon (1024×1024 PNG). Usage: swift make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// Rounded square with red gradient (macOS icon grid: 824pt body, 100pt margin).
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(path)
ctx.setFillColor(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(path)
ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [
    CGColor(srgbRed: 1.0, green: 0.36, blue: 0.30, alpha: 1),
    CGColor(srgbRed: 0.78, green: 0.06, blue: 0.10, alpha: 1),
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()

// Viewfinder corners.
ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
ctx.setLineWidth(56)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
let inset: CGFloat = 250, arm: CGFloat = 130
let lo = inset, hi = size - inset
for (x, y, dx, dy) in [(lo, lo, 1.0, 1.0), (hi, lo, -1.0, 1.0), (lo, hi, 1.0, -1.0), (hi, hi, -1.0, -1.0)] {
    ctx.move(to: CGPoint(x: x + dx * arm, y: y))
    ctx.addLine(to: CGPoint(x: x, y: y))
    ctx.addLine(to: CGPoint(x: x, y: y + dy * arm))
}
ctx.strokePath()

// Lens dot.
ctx.setFillColor(CGColor(gray: 1, alpha: 1))
ctx.fillEllipse(in: CGRect(x: 512 - 95, y: 512 - 95, width: 190, height: 190))
ctx.setFillColor(CGColor(srgbRed: 0.85, green: 0.12, blue: 0.12, alpha: 1))
ctx.fillEllipse(in: CGRect(x: 512 - 45, y: 512 - 45, width: 90, height: 90))

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
