import AppKit
import CoreImage

/// Whole-image effects (Greenshot's "Effects" menu). All work on pixels.
enum ImageEffect: String, CaseIterable, Identifiable {
    case dropShadow, tornEdges, border, grayscale, invert, rotateLeft, rotateRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dropShadow: return "Drop Shadow"
        case .tornEdges: return "Torn Edges"
        case .border: return "Border (line color & width)"
        case .grayscale: return "Grayscale"
        case .invert: return "Invert Colors"
        case .rotateLeft: return "Rotate Left"
        case .rotateRight: return "Rotate Right"
        }
    }

    var symbol: String {
        switch self {
        case .dropShadow: return "shadow"
        case .tornEdges: return "scissors"
        case .border: return "square.dashed"
        case .grayscale: return "circle.lefthalf.filled"
        case .invert: return "circle.righthalf.filled.inverse"
        case .rotateLeft: return "rotate.left"
        case .rotateRight: return "rotate.right"
        }
    }

    func apply(to img: CGImage, scale s: CGFloat, color: CGColor, width: CGFloat) -> CGImage? {
        switch self {
        case .dropShadow: return Effects.dropShadow(img, scale: s)
        case .tornEdges: return Effects.tornEdges(img, scale: s).flatMap { Effects.dropShadow($0, scale: s) }
        case .border: return Effects.border(img, color: color, width: max(1, width) * s)
        case .grayscale: return Effects.ci(img) { $0.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0]) }
        case .invert: return Effects.ci(img) { $0.applyingFilter("CIColorInvert") }
        case .rotateLeft: return Effects.rotate(img, clockwise: false)
        case .rotateRight: return Effects.rotate(img, clockwise: true)
        }
    }
}

enum Effects {
    private static let ciContext = CIContext()

    static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    static func ci(_ img: CGImage, _ transform: (CIImage) -> CIImage) -> CGImage? {
        let input = CIImage(cgImage: img)
        return ciContext.createCGImage(transform(input), from: input.extent)
    }

    static func dropShadow(_ img: CGImage, scale s: CGFloat) -> CGImage? {
        let blur = 10 * s, offset = 4 * s
        let margin = Int((blur * 1.5 + offset).rounded())
        guard let ctx = context(width: img.width + margin * 2, height: img.height + margin * 2) else { return nil }
        ctx.setShadow(offset: CGSize(width: offset, height: -offset), blur: blur, color: CGColor(gray: 0, alpha: 0.55))
        ctx.draw(img, in: CGRect(x: margin, y: margin, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func border(_ img: CGImage, color: CGColor, width: CGFloat) -> CGImage? {
        let b = Int(width.rounded())
        guard let ctx = context(width: img.width + b * 2, height: img.height + b * 2) else { return nil }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.clear(CGRect(x: b, y: b, width: img.width, height: img.height))
        ctx.draw(img, in: CGRect(x: b, y: b, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func rotate(_ img: CGImage, clockwise: Bool) -> CGImage? {
        guard let ctx = context(width: img.height, height: img.width) else { return nil }
        if clockwise {
            ctx.translateBy(x: 0, y: CGFloat(img.width))
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: CGFloat(img.height), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    /// Jagged "torn paper" outline on all four sides.
    static func tornEdges(_ img: CGImage, scale s: CGFloat) -> CGImage? {
        let w = CGFloat(img.width), h = CGFloat(img.height)
        let tooth = 12 * s, depth = 7 * s
        var rng = SystemRandomNumberGenerator()
        func jitter() -> CGFloat { CGFloat.random(in: 0.25...1, using: &rng) * depth }

        let path = CGMutablePath()
        // Bottom edge (CG origin bottom-left), left → right.
        path.move(to: CGPoint(x: 0, y: jitter()))
        var x: CGFloat = 0
        while x < w { x = min(w, x + tooth); path.addLine(to: CGPoint(x: x, y: jitter())) }
        // Right edge, bottom → top.
        var y: CGFloat = 0
        while y < h { y = min(h, y + tooth); path.addLine(to: CGPoint(x: w - jitter(), y: y)) }
        // Top edge, right → left.
        x = w
        while x > 0 { x = max(0, x - tooth); path.addLine(to: CGPoint(x: x, y: h - jitter())) }
        // Left edge, top → bottom.
        y = h
        while y > 0 { y = max(0, y - tooth); path.addLine(to: CGPoint(x: jitter(), y: y)) }
        path.closeSubpath()

        guard let ctx = context(width: img.width, height: img.height) else { return nil }
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
