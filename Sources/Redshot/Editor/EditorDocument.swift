import AppKit
import CoreImage

/// Base image + annotation elements, with snapshot-based undo.
/// Model coordinates are points (image pixels / scale), origin top-left.
final class EditorDocument {
    private(set) var base: CGImage
    private(set) var scale: CGFloat
    var elements: [Element] = []
    var title: String
    var fileURL: URL?
    var date = Date()
    var dirty = false
    var onChange: (() -> Void)?

    private struct Snapshot {
        let base: CGImage
        let scale: CGFloat
        let elements: [Element]
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var cache: [String: CGImage] = [:]
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    init(image: CGImage, scale: CGFloat, title: String) {
        base = image
        self.scale = scale
        self.title = title
    }

    var size: CGSize { CGSize(width: CGFloat(base.width) / scale, height: CGFloat(base.height) / scale) }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var hasAlpha: Bool {
        switch base.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    // MARK: Undo

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private func snapshot() -> Snapshot { Snapshot(base: base, scale: scale, elements: elements.map { $0.copy() }) }

    private func restore(_ s: Snapshot) {
        if s.base !== base { cache.removeAll() }
        base = s.base
        scale = s.scale
        elements = s.elements.map { $0.copy() }
    }

    /// Call before every modification.
    func checkpoint() {
        undoStack.append(snapshot())
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack.removeAll()
        changed()
    }

    /// Drops the last checkpoint (e.g. when a new element was discarded).
    func discardCheckpoint() {
        _ = undoStack.popLast()
        changed()
    }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(snapshot())
        restore(s)
        changed()
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(snapshot())
        restore(s)
        changed()
    }

    func changed() {
        dirty = true
        onChange?()
    }

    // MARK: Editing

    func counterNumber(for e: CounterElement) -> Int {
        (elements.filter { $0 is CounterElement }.firstIndex { $0 === e } ?? 0) + 1
    }

    func replaceBase(_ image: CGImage, scale newScale: CGFloat? = nil) {
        base = image
        if let newScale { scale = newScale }
        cache.removeAll()
    }

    func crop(to r: CGRect) {
        let px = CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale).integral
            .intersection(CGRect(x: 0, y: 0, width: base.width, height: base.height))
        guard let cropped = base.cropping(to: px) else { return }
        let shift = CGVector(dx: -px.minX / scale, dy: -px.minY / scale)
        elements.forEach { $0.translate(by: shift) }
        replaceBase(cropped)
    }

    /// Bakes all elements into the base image.
    func flatten() {
        guard !elements.isEmpty, let img = render() else { return }
        elements.removeAll()
        replaceBase(img)
    }

    // MARK: Filters for obfuscation / highlight

    enum Filter {
        case pixelate(CGFloat), blur(CGFloat), grayscale

        var key: String {
            switch self {
            case .pixelate(let v): return "pixelate\(v)"
            case .blur(let v): return "blur\(v)"
            case .grayscale: return "gray"
            }
        }
    }

    func filtered(_ f: Filter) -> CGImage? {
        if let c = cache[f.key] { return c }
        let input = CIImage(cgImage: base)
        let extent = input.extent
        var output: CIImage?
        switch f {
        case .pixelate(let v):
            output = input.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: max(2, v * scale),
                kCIInputCenterKey: CIVector(x: 0, y: 0),
            ]).cropped(to: extent)
        case .blur(let v):
            output = input.clampedToExtent().applyingGaussianBlur(sigma: max(1, v * scale * 0.6)).cropped(to: extent)
        case .grayscale:
            output = input.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        }
        guard let output, let img = Self.ciContext.createCGImage(output, from: extent) else { return nil }
        cache[f.key] = img
        return img
    }

    // MARK: Rendering

    func drawContent(in ctx: CGContext) {
        Draw.image(base, in: bounds, ctx: ctx)
        for e in elements {
            ctx.saveGState()
            e.draw(in: ctx, doc: self)
            ctx.restoreGState()
        }
    }

    /// Full-resolution image of base + elements.
    func render() -> CGImage? {
        let w = base.width, h = base.height
        let space = base.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        drawContent(in: ctx)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    func renderCapture() -> Capture? {
        guard let img = render() else { return nil }
        return Capture(image: img, scale: scale, title: title, date: date)
    }
}
