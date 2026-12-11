import AppKit

// MARK: - Tools & styles

enum Tool: String, CaseIterable, Identifiable {
    case select, rectangle, ellipse, line, arrow, freehand, text, bubble, counter, highlight, obfuscate, crop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .freehand: return "Freehand"
        case .text: return "Text"
        case .bubble: return "Speech Bubble"
        case .counter: return "Counter"
        case .highlight: return "Highlight"
        case .obfuscate: return "Obfuscate"
        case .crop: return "Crop"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .freehand: return "scribble"
        case .text: return "textformat"
        case .bubble: return "bubble.left"
        case .counter: return "1.circle"
        case .highlight: return "highlighter"
        case .obfuscate: return "checkerboard.rectangle"
        case .crop: return "crop"
        }
    }

    var shortcut: String {
        switch self {
        case .select: return "v"
        case .rectangle: return "r"
        case .ellipse: return "e"
        case .line: return "l"
        case .arrow: return "a"
        case .freehand: return "f"
        case .text: return "t"
        case .bubble: return "s"
        case .counter: return "i"
        case .highlight: return "h"
        case .obfuscate: return "o"
        case .crop: return "c"
        }
    }

    static func forShortcut(_ s: String) -> Tool? { allCases.first { $0.shortcut == s } }

    struct Props: OptionSet {
        let rawValue: Int
        static let lineColor = Props(rawValue: 1)
        static let fillColor = Props(rawValue: 2)
        static let lineWidth = Props(rawValue: 4)
        static let shadow = Props(rawValue: 8)
        static let font = Props(rawValue: 16)
        static let arrows = Props(rawValue: 32)
        static let obfuscate = Props(rawValue: 64)
        static let highlight = Props(rawValue: 128)
    }

    var props: Props {
        switch self {
        case .select, .crop: return []
        case .rectangle, .ellipse: return [.lineColor, .fillColor, .lineWidth, .shadow]
        case .line, .freehand: return [.lineColor, .lineWidth, .shadow]
        case .arrow: return [.lineColor, .lineWidth, .shadow, .arrows]
        case .text: return [.lineColor, .fillColor, .font, .shadow]
        case .bubble: return [.lineColor, .fillColor, .lineWidth, .font, .shadow]
        case .counter: return [.lineColor, .font, .shadow]
        case .highlight: return [.lineColor, .highlight]
        case .obfuscate: return [.obfuscate]
        }
    }

    var lineColorLabel: String {
        switch self {
        case .text: return "Text"
        case .counter, .highlight: return "Color"
        default: return "Line"
        }
    }

    var fillColorLabel: String { self == .text ? "Background" : "Fill" }
}

enum ArrowHeads: String, CaseIterable, Identifiable {
    case none, start, end, both
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .none: return "line.diagonal"
        case .start: return "arrow.down.left"
        case .end: return "arrow.up.right"
        case .both: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

enum ObfuscateMode: String, CaseIterable, Identifiable {
    case pixelate, blur
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum HighlightMode: String, CaseIterable, Identifiable {
    case text, area, grayscale, magnify
    var id: String { rawValue }
    var title: String {
        switch self {
        case .text: return "Text marker"
        case .area: return "Area (dim rest)"
        case .grayscale: return "Grayscale"
        case .magnify: return "Magnify"
        }
    }
}

enum Palette {
    static let red = CGColor(srgbRed: 0.92, green: 0.15, blue: 0.15, alpha: 1)
    static let yellow = CGColor(srgbRed: 1, green: 0.92, blue: 0.2, alpha: 1)
    static let blue = CGColor(srgbRed: 0.1, green: 0.38, blue: 0.85, alpha: 1)
    static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    static let clear = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)
}

struct Style {
    var lineColor: CGColor = Palette.red
    var fillColor: CGColor = Palette.clear
    var lineWidth: CGFloat = 2
    var shadow = true
    var fontSize: CGFloat = 18
    var bold = false
    var arrowHeads: ArrowHeads = .end
    var obfuscate: ObfuscateMode = .pixelate
    var strength: CGFloat = 10
    var highlight: HighlightMode = .text

    static func defaults(for tool: Tool) -> Style {
        var s = Style()
        switch tool {
        case .line: s.arrowHeads = .none
        case .freehand: s.lineWidth = 3
        case .text: s.shadow = false
        case .bubble:
            s.lineColor = Palette.blue
            s.fillColor = Palette.white
            s.fontSize = 16
        case .counter: s.fontSize = 16
        case .highlight: s.lineColor = Palette.yellow
        default: break
        }
        return s
    }
}

// MARK: - Drawing helpers

enum Draw {
    /// Draws a CGImage upright into a flipped (top-left origin) context.
    static func image(_ img: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    static func withShadow(_ on: Bool, _ ctx: CGContext, _ body: () -> Void) {
        guard on else { body(); return }
        ctx.saveGState()
        let s = abs(ctx.ctm.a)
        ctx.setShadow(offset: CGSize(width: 2 * s, height: -2 * s), blur: 4 * s,
                      color: CGColor(gray: 0, alpha: 0.5))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

extension CGPoint {
    static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
}

// MARK: - Elements

class Element {
    var style: Style
    let kind: Tool

    init(kind: Tool, style: Style) {
        self.kind = kind
        self.style = style
    }

    func copy() -> Element { fatalError("abstract") }
    var bounds: CGRect { .zero }
    func draw(in ctx: CGContext, doc: EditorDocument) {}
    func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool { bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p) }
    func handles() -> [CGPoint] { [] }
    func moveHandle(_ index: Int, to p: CGPoint, constrain: Bool) {}
    func translate(by d: CGVector) {}
    func creationDrag(to p: CGPoint, constrain: Bool) {}
    func normalize() {}
    /// Whether the element is too small to keep after creation.
    var isDegenerate: Bool { bounds.width < 3 && bounds.height < 3 }

    static func make(tool: Tool, at p: CGPoint, style: Style) -> Element? {
        switch tool {
        case .rectangle: return RectangleElement(kind: .rectangle, p1: p, style: style)
        case .ellipse: return EllipseElement(kind: .ellipse, p1: p, style: style)
        case .line, .arrow: return LineElement(kind: tool, p1: p, style: style)
        case .freehand: return FreehandElement(start: p, style: style)
        case .text: return TextElement(kind: .text, p1: p, style: style)
        case .bubble: return BubbleElement(kind: .bubble, p1: p, style: style)
        case .counter: return CounterElement(center: p, style: style)
        case .highlight: return HighlightElement(kind: .highlight, p1: p, style: style)
        case .obfuscate: return ObfuscateElement(kind: .obfuscate, p1: p, style: style)
        case .select, .crop: return nil
        }
    }
}

/// Element defined by two corner points (kept unnormalized while dragging handles).
class RectElement: Element {
    var p1: CGPoint
    var p2: CGPoint

    init(kind: Tool, p1: CGPoint, style: Style) {
        self.p1 = p1
        self.p2 = p1
        super.init(kind: kind, style: style)
    }

    var rect: CGRect {
        CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
    }

    override var bounds: CGRect { rect }

    /// Handle positions on a 3×3 grid (x index, y index), centre excluded.
    static let grid: [(Int, Int)] = [(0, 0), (1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1)]

    override func handles() -> [CGPoint] {
        let xs = [p1.x, (p1.x + p2.x) / 2, p2.x], ys = [p1.y, (p1.y + p2.y) / 2, p2.y]
        return RectElement.grid.map { CGPoint(x: xs[$0.0], y: ys[$0.1]) }
    }

    override func moveHandle(_ index: Int, to p: CGPoint, constrain: Bool) {
        guard index < 8 else { return }
        let (hx, hy) = RectElement.grid[index]
        if hx == 0 { p1.x = p.x } else if hx == 2 { p2.x = p.x }
        if hy == 0 { p1.y = p.y } else if hy == 2 { p2.y = p.y }
        if constrain, hx != 1, hy != 1 {
            // Keep it square, anchored at the opposite corner.
            let ax = hx == 0 ? p2.x : p1.x, ay = hy == 0 ? p2.y : p1.y
            let side = max(abs(p.x - ax), abs(p.y - ay))
            let nx = ax + (p.x < ax ? -side : side), ny = ay + (p.y < ay ? -side : side)
            if hx == 0 { p1.x = nx } else { p2.x = nx }
            if hy == 0 { p1.y = ny } else { p2.y = ny }
        }
    }

    override func translate(by d: CGVector) {
        p1 = p1 + d
        p2 = p2 + d
    }

    override func creationDrag(to p: CGPoint, constrain: Bool) {
        if constrain {
            let side = max(abs(p.x - p1.x), abs(p.y - p1.y))
            p2 = CGPoint(x: p1.x + (p.x < p1.x ? -side : side), y: p1.y + (p.y < p1.y ? -side : side))
        } else {
            p2 = p
        }
    }

    override func normalize() {
        let r = rect
        p1 = r.origin
        p2 = CGPoint(x: r.maxX, y: r.maxY)
    }

    func copyGeometry(to e: RectElement) -> RectElement {
        e.p1 = p1
        e.p2 = p2
        return e
    }

    func strokeAndFill(_ path: CGPath, _ ctx: CGContext) {
        Draw.withShadow(style.shadow, ctx) {
            if style.fillColor.alpha > 0 {
                ctx.addPath(path)
                ctx.setFillColor(style.fillColor)
                ctx.fillPath()
            }
            if style.lineWidth > 0 {
                ctx.addPath(path)
                ctx.setStrokeColor(style.lineColor)
                ctx.setLineWidth(style.lineWidth)
                ctx.setLineJoin(.round)
                ctx.strokePath()
            }
        }
    }
}

final class RectangleElement: RectElement {
    override func copy() -> Element { copyGeometry(to: RectangleElement(kind: kind, p1: p1, style: style)) }
    override func draw(in ctx: CGContext, doc: EditorDocument) {
        strokeAndFill(CGPath(rect: rect, transform: nil), ctx)
    }
}

final class EllipseElement: RectElement {
    override func copy() -> Element { copyGeometry(to: EllipseElement(kind: kind, p1: p1, style: style)) }
    override func draw(in ctx: CGContext, doc: EditorDocument) {
        strokeAndFill(CGPath(ellipseIn: rect, transform: nil), ctx)
    }
}

final class LineElement: Element {
    var p1: CGPoint
    var p2: CGPoint

    init(kind: Tool, p1: CGPoint, style: Style) {
        self.p1 = p1
        self.p2 = p1
        super.init(kind: kind, style: style)
    }

    override func copy() -> Element {
        let e = LineElement(kind: kind, p1: p1, style: style)
        e.p2 = p2
        return e
    }

    override var bounds: CGRect {
        CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
    }

    override var isDegenerate: Bool { hypot(p2.x - p1.x, p2.y - p1.y) < 4 }

    override func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        Draw.distance(p, toSegment: p1, p2) <= tolerance + style.lineWidth / 2 + 2
    }

    override func handles() -> [CGPoint] { [p1, p2] }

    override func moveHandle(_ index: Int, to p: CGPoint, constrain: Bool) {
        if index == 0 { p1 = constrain ? snap(p, from: p2) : p } else { p2 = constrain ? snap(p, from: p1) : p }
    }

    override func translate(by d: CGVector) {
        p1 = p1 + d
        p2 = p2 + d
    }

    override func creationDrag(to p: CGPoint, constrain: Bool) { p2 = constrain ? snap(p, from: p1) : p }

    /// Snap to multiples of 45°.
    private func snap(_ p: CGPoint, from o: CGPoint) -> CGPoint {
        let dx = p.x - o.x, dy = p.y - o.y
        let len = hypot(dx, dy)
        let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        return CGPoint(x: o.x + cos(angle) * len, y: o.y + sin(angle) * len)
    }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        let heads: ArrowHeads = kind == .arrow ? style.arrowHeads : .none
        let len = hypot(p2.x - p1.x, p2.y - p1.y)
        guard len > 0.5 else { return }
        let dir = CGVector(dx: (p2.x - p1.x) / len, dy: (p2.y - p1.y) / len)
        let head = max(10, style.lineWidth * 4)
        let showHeads = len > head * 1.2
        var a = p1, b = p2
        if showHeads && (heads == .end || heads == .both) { b = CGPoint(x: p2.x - dir.dx * head * 0.7, y: p2.y - dir.dy * head * 0.7) }
        if showHeads && (heads == .start || heads == .both) { a = CGPoint(x: p1.x + dir.dx * head * 0.7, y: p1.y + dir.dy * head * 0.7) }

        Draw.withShadow(style.shadow, ctx) {
            ctx.setStrokeColor(style.lineColor)
            ctx.setFillColor(style.lineColor)
            ctx.setLineWidth(style.lineWidth)
            ctx.setLineCap(.round)
            ctx.move(to: a)
            ctx.addLine(to: b)
            ctx.strokePath()
            if showHeads && (heads == .end || heads == .both) { arrowHead(at: p2, dir: dir, size: head, ctx) }
            if showHeads && (heads == .start || heads == .both) {
                arrowHead(at: p1, dir: CGVector(dx: -dir.dx, dy: -dir.dy), size: head, ctx)
            }
        }
    }

    private func arrowHead(at tip: CGPoint, dir: CGVector, size: CGFloat, _ ctx: CGContext) {
        let base = CGPoint(x: tip.x - dir.dx * size, y: tip.y - dir.dy * size)
        let perp = CGVector(dx: -dir.dy, dy: dir.dx)
        let half = size * 0.55
        ctx.move(to: tip)
        ctx.addLine(to: CGPoint(x: base.x + perp.dx * half, y: base.y + perp.dy * half))
        ctx.addLine(to: CGPoint(x: base.x - perp.dx * half, y: base.y - perp.dy * half))
        ctx.closePath()
        ctx.fillPath()
    }
}

final class FreehandElement: Element {
    var points: [CGPoint]

    init(start: CGPoint, style: Style) {
        points = [start]
        super.init(kind: .freehand, style: style)
    }

    override func copy() -> Element {
        let e = FreehandElement(start: .zero, style: style)
        e.points = points
        return e
    }

    override var bounds: CGRect {
        guard let f = points.first else { return .zero }
        return points.reduce(CGRect(origin: f, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    override var isDegenerate: Bool { points.count < 2 }

    override func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        let tol = tolerance + style.lineWidth / 2 + 2
        guard bounds.insetBy(dx: -tol, dy: -tol).contains(p) else { return false }
        return zip(points, points.dropFirst()).contains { Draw.distance(p, toSegment: $0, $1) <= tol }
    }

    override func translate(by d: CGVector) { points = points.map { $0 + d } }

    override func creationDrag(to p: CGPoint, constrain: Bool) {
        if let last = points.last, hypot(p.x - last.x, p.y - last.y) < 1.5 { return }
        points.append(p)
    }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        guard points.count > 1 else { return }
        let path = CGMutablePath()
        path.move(to: points[0])
        for i in 1..<points.count {
            let prev = points[i - 1], cur = points[i]
            path.addQuadCurve(to: CGPoint(x: (prev.x + cur.x) / 2, y: (prev.y + cur.y) / 2), control: prev)
        }
        path.addLine(to: points[points.count - 1])
        Draw.withShadow(style.shadow, ctx) {
            ctx.addPath(path)
            ctx.setStrokeColor(style.lineColor)
            ctx.setLineWidth(style.lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
    }
}

class TextElement: RectElement {
    var text = ""
    var isEditing = false

    override func copy() -> Element {
        let e = TextElement(kind: kind, p1: p1, style: style)
        e.text = text
        return copyGeometry(to: e)
    }

    override var isDegenerate: Bool { false }

    var textInset: CGSize { CGSize(width: 6, height: 4) }
    var textRect: CGRect { rect.insetBy(dx: textInset.width, dy: textInset.height) }

    func font(zoom: CGFloat = 1) -> NSFont {
        style.bold ? .boldSystemFont(ofSize: style.fontSize * zoom) : .systemFont(ofSize: style.fontSize * zoom)
    }

    var textColor: NSColor { NSColor(cgColor: style.lineColor) ?? .red }

    func drawText(_ ctx: CGContext) {
        guard !isEditing, !text.isEmpty else { return }
        let attr = NSAttributedString(string: text, attributes: [.font: font(), .foregroundColor: textColor])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attr.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        Draw.withShadow(style.shadow, ctx) {
            if style.fillColor.alpha > 0 {
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
                ctx.setFillColor(style.fillColor)
                ctx.fillPath()
            }
            drawText(ctx)
        }
    }

    /// Default box when the user just clicked instead of dragging.
    func applyDefaultSize() {
        p2 = CGPoint(x: p1.x + 220, y: p1.y + style.fontSize * 1.35 + textInset.height * 2)
    }
}

final class BubbleElement: TextElement {
    var tail = CGPoint.zero

    override func copy() -> Element {
        let e = BubbleElement(kind: kind, p1: p1, style: style)
        e.text = text
        e.tail = tail
        return copyGeometry(to: e)
    }

    override var textInset: CGSize { CGSize(width: 12, height: 10) }
    override var bounds: CGRect { rect.union(CGRect(origin: tail, size: .zero)) }

    override func contains(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
            || Draw.distance(p, toSegment: CGPoint(x: rect.midX, y: rect.midY), tail) <= tolerance + 4
    }

    override func handles() -> [CGPoint] { super.handles() + [tail] }

    override func moveHandle(_ index: Int, to p: CGPoint, constrain: Bool) {
        if index == 8 { tail = p } else { super.moveHandle(index, to: p, constrain: constrain) }
    }

    override func translate(by d: CGVector) {
        super.translate(by: d)
        tail = tail + d
    }

    override func creationDrag(to p: CGPoint, constrain: Bool) {
        super.creationDrag(to: p, constrain: constrain)
        placeDefaultTail()
    }

    func placeDefaultTail() {
        let r = rect
        tail = CGPoint(x: r.minX + r.width * 0.2, y: r.maxY + max(30, r.height * 0.6))
    }

    override func applyDefaultSize() {
        p2 = CGPoint(x: p1.x + 200, y: p1.y + 70)
        placeDefaultTail()
    }

    var shape: CGPath {
        let r = rect
        let body = CGPath(roundedRect: r, cornerWidth: min(14, r.width / 2), cornerHeight: min(14, r.height / 2), transform: nil)
        let c = CGPoint(x: r.midX, y: r.midY)
        let len = hypot(tail.x - c.x, tail.y - c.y)
        guard len > 1, !r.contains(tail) else { return body }
        let perp = CGVector(dx: -(tail.y - c.y) / len, dy: (tail.x - c.x) / len)
        let half = min(r.width, r.height) * 0.18
        let tri = CGMutablePath()
        tri.move(to: tail)
        tri.addLine(to: CGPoint(x: c.x + perp.dx * half, y: c.y + perp.dy * half))
        tri.addLine(to: CGPoint(x: c.x - perp.dx * half, y: c.y - perp.dy * half))
        tri.closeSubpath()
        return body.union(tri)
    }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        strokeAndFill(shape, ctx)
        drawText(ctx)
    }
}

final class CounterElement: Element {
    var center: CGPoint

    init(center: CGPoint, style: Style) {
        self.center = center
        super.init(kind: .counter, style: style)
    }

    override func copy() -> Element { CounterElement(center: center, style: style) }

    var radius: CGFloat { style.fontSize * 0.75 + 6 }
    override var bounds: CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }
    override var isDegenerate: Bool { false }
    override func translate(by d: CGVector) { center = center + d }
    override func creationDrag(to p: CGPoint, constrain: Bool) { center = p }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        let number = doc.counterNumber(for: self)
        Draw.withShadow(style.shadow, ctx) {
            ctx.setFillColor(style.lineColor)
            ctx.fillEllipse(in: bounds)
            ctx.setStrokeColor(Palette.white)
            ctx.setLineWidth(max(1.5, style.fontSize / 10))
            ctx.strokeEllipse(in: bounds.insetBy(dx: 1, dy: 1))
        }
        let attr = NSAttributedString(string: "\(number)", attributes: [
            .font: NSFont.systemFont(ofSize: style.fontSize, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let size = attr.size()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        attr.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class HighlightElement: RectElement {
    override func copy() -> Element { copyGeometry(to: HighlightElement(kind: kind, p1: p1, style: style)) }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        let r = rect
        ctx.saveGState()
        switch style.highlight {
        case .text:
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(style.lineColor)
            ctx.fill(r)
        case .area:
            let path = CGMutablePath()
            path.addRect(doc.bounds)
            path.addRect(r)
            ctx.addPath(path)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
            ctx.fillPath(using: .evenOdd)
        case .grayscale:
            ctx.clip(to: r)
            if let gray = doc.filtered(.grayscale) { Draw.image(gray, in: doc.bounds, ctx: ctx) }
        case .magnify:
            ctx.clip(to: r)
            let c = CGPoint(x: r.midX, y: r.midY), s = doc.size
            Draw.image(doc.base, in: CGRect(x: c.x - c.x * 2, y: c.y - c.y * 2, width: s.width * 2, height: s.height * 2), ctx: ctx)
            ctx.resetClip()
            ctx.setStrokeColor(CGColor(gray: 0.3, alpha: 0.8))
            ctx.setLineWidth(1)
            ctx.stroke(r)
        }
        ctx.restoreGState()
    }
}

final class ObfuscateElement: RectElement {
    override func copy() -> Element { copyGeometry(to: ObfuscateElement(kind: kind, p1: p1, style: style)) }

    override func draw(in ctx: CGContext, doc: EditorDocument) {
        let filter: EditorDocument.Filter = style.obfuscate == .pixelate ? .pixelate(style.strength) : .blur(style.strength)
        guard let img = doc.filtered(filter) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        Draw.image(img, in: doc.bounds, ctx: ctx)
        ctx.restoreGState()
    }
}

/// Crop frame (not part of the document).
final class CropBox: RectElement {
    init(at p: CGPoint) { super.init(kind: .crop, p1: p, style: Style()) }
    override func copy() -> Element { copyGeometry(to: CropBox(at: p1)) }
}
