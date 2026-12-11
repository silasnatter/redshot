import AppKit

/// Keeps the document centred when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

@MainActor
final class CanvasView: NSView, NSTextViewDelegate {
    let doc: EditorDocument
    unowned let state: EditorState

    var zoom: CGFloat = 1 {
        didSet {
            zoom = min(max(zoom, 0.05), 16)
            updateSize()
            state.zoom = zoom
        }
    }

    private(set) var selected: Element? {
        didSet {
            state.selectionChanged(selected)
            needsDisplay = true
        }
    }

    private enum Drag {
        case none
        case creating(Element)
        case moving(Element, last: CGPoint, started: Bool)
        case handle(Element, index: Int, started: Bool)
        case cropping(CropBox, handle: Int?)
    }

    private var drag: Drag = .none
    private(set) var cropBox: CropBox?
    private var textView: NSTextView?
    private var editingText: TextElement?
    private var lastStyleCheckpoint = Date.distantPast
    private weak var lastStyleTarget: Element?

    init(doc: EditorDocument, state: EditorState) {
        self.doc = doc
        self.state = state
        super.init(frame: NSRect(origin: .zero, size: doc.size))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func updateSize() {
        setFrameSize(NSSize(width: (doc.size.width * zoom).rounded(), height: (doc.size.height * zoom).rounded()))
        positionTextView()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    private func modelPoint(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x / zoom, y: p.y / zoom)
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * zoom, y: r.minY * zoom, width: r.width * zoom, height: r.height * zoom)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if doc.hasAlpha { drawChecker(ctx, dirtyRect) }

        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.interpolationQuality = zoom >= 2 ? .none : .high
        doc.drawContent(in: ctx)
        ctx.restoreGState()

        if let el = selected { drawSelection(el, ctx) }
        if let box = cropBox { drawCrop(box, ctx) }
    }

    private func drawChecker(_ ctx: CGContext, _ dirty: CGRect) {
        let size: CGFloat = 8
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(dirty)
        ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
        var y = (dirty.minY / size).rounded(.down) * size
        while y < dirty.maxY {
            var x = (dirty.minX / size).rounded(.down) * size
            while x < dirty.maxX {
                if (Int(x / size) + Int(y / size)) % 2 == 0 { ctx.fill(CGRect(x: x, y: y, width: size, height: size)) }
                x += size
            }
            y += size
        }
    }

    private func drawHandles(_ points: [CGPoint], _ ctx: CGContext, color: CGColor) {
        for h in points {
            let r = CGRect(x: h.x * zoom - 4, y: h.y * zoom - 4, width: 8, height: 8)
            ctx.setFillColor(.white)
            ctx.fill(r)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(1)
            ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    private func drawSelection(_ el: Element, _ ctx: CGContext) {
        let accent = NSColor.controlAccentColor.cgColor
        if !(el is LineElement) {
            let r = viewRect(el is BubbleElement ? (el as! BubbleElement).rect : el.bounds).insetBy(dx: -3, dy: -3)
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.stroke(r)
            ctx.setLineDash(phase: 0, lengths: [])
        }
        if editingText == nil { drawHandles(el.handles(), ctx, color: accent) }
    }

    private func drawCrop(_ box: CropBox, _ ctx: CGContext) {
        let r = viewRect(box.rect)
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addRect(r)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
        ctx.fillPath(using: .evenOdd)
        ctx.setStrokeColor(.white)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        ctx.setLineDash(phase: 0, lengths: [])
        drawHandles(box.handles(), ctx, color: CGColor(gray: 0.2, alpha: 1))

        let px = "\(Int((box.rect.width * doc.scale).rounded())) × \(Int((box.rect.height * doc.scale).rounded()))  ·  ↩ apply  ·  esc cancel"
        let attr = NSAttributedString(string: px, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let size = attr.size()
        var label = CGRect(x: r.minX, y: r.maxY + 6, width: size.width + 12, height: size.height + 4)
        if label.maxY > bounds.maxY { label.origin.y = r.maxY - label.height - 6 }
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.75))
        ctx.addPath(CGPath(roundedRect: label, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        attr.draw(at: CGPoint(x: label.minX + 6, y: label.minY + 2))
    }

    // MARK: Cursor

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: state.tool == .select ? .arrow : .crosshair)
    }

    // MARK: Hit testing

    private func handleIndex(of el: Element, at p: CGPoint) -> Int? {
        let tol = 6 / zoom
        return el.handles().lastIndex { abs($0.x - p.x) <= tol && abs($0.y - p.y) <= tol }
    }

    private func element(at p: CGPoint) -> Element? {
        doc.elements.reversed().first { $0.contains(p, tolerance: 4 / zoom) }
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        let hadText = editingText != nil
        endTextEditing()
        window?.makeFirstResponder(self)
        let p = modelPoint(e)

        if state.tool == .crop {
            if let box = cropBox, let h = handleIndex(of: box, at: p) {
                drag = .cropping(box, handle: h)
            } else {
                let box = CropBox(at: p)
                cropBox = box
                state.cropActive = true
                drag = .cropping(box, handle: nil)
            }
            needsDisplay = true
            return
        }

        // Handles of the selected element work with every tool.
        if let sel = selected, let h = handleIndex(of: sel, at: p) {
            drag = .handle(sel, index: h, started: false)
            return
        }

        if state.tool == .select {
            if let hit = element(at: p) {
                selected = hit
                if e.clickCount == 2, let t = hit as? TextElement {
                    beginTextEditing(t, checkpoint: true)
                    return
                }
                drag = .moving(hit, last: p, started: false)
            } else {
                selected = nil
            }
            return
        }

        if hadText { return } // first click only finishes text editing

        // Clicking an existing element with a drawing tool while it's selected moves it.
        if let sel = selected, sel.contains(p, tolerance: 2 / zoom), sel.kind == state.tool {
            drag = .moving(sel, last: p, started: false)
            return
        }

        guard let el = Element.make(tool: state.tool, at: p, style: state.style) else { return }
        doc.checkpoint()
        doc.elements.append(el)
        selected = el
        drag = .creating(el)
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        let p = modelPoint(e)
        let shift = e.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            return
        case .creating(let el):
            el.creationDrag(to: p, constrain: shift)
        case .moving(let el, let last, let started):
            if !started { doc.checkpoint() }
            el.translate(by: CGVector(dx: p.x - last.x, dy: p.y - last.y))
            drag = .moving(el, last: p, started: true)
        case .handle(let el, let index, let started):
            if !started { doc.checkpoint() }
            el.moveHandle(index, to: p, constrain: shift)
            drag = .handle(el, index: index, started: true)
        case .cropping(let box, let handle):
            let clamped = CGPoint(x: min(max(p.x, 0), doc.size.width), y: min(max(p.y, 0), doc.size.height))
            if let handle { box.moveHandle(handle, to: clamped, constrain: false) } else { box.creationDrag(to: clamped, constrain: shift) }
        }
        autoscroll(with: e)
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        defer { drag = .none; needsDisplay = true }
        switch drag {
        case .creating(let el):
            if let t = el as? TextElement {
                if t.rect.width < 20 || t.rect.height < 10 { t.applyDefaultSize() }
                t.normalize()
                beginTextEditing(t, checkpoint: false)
                return
            }
            if el.isDegenerate {
                doc.elements.removeAll { $0 === el }
                doc.discardCheckpoint()
                selected = nil
                return
            }
            el.normalize()
        case .moving(let el, _, _), .handle(let el, _, _):
            el.normalize()
            if let t = el as? TextElement { t.normalize() }
        case .cropping(let box, _):
            box.normalize()
            if box.rect.width < 2 || box.rect.height < 2 { cancelCrop() }
        case .none:
            break
        }
    }

    override func magnify(with event: NSEvent) {
        zoom *= 1 + event.magnification
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = modelPoint(event)
        guard let hit = element(at: p) else { return nil }
        selected = hit
        let menu = NSMenu()
        menu.addItem(ActionMenuItem("Duplicate", symbol: "plus.square.on.square") { [weak self] in self?.duplicateSelection() })
        menu.addItem(ActionMenuItem("Bring to Front", symbol: "square.3.layers.3d.top.filled") { [weak self] in self?.arrange(front: true) })
        menu.addItem(ActionMenuItem("Send to Back", symbol: "square.3.layers.3d.bottom.filled") { [weak self] in self?.arrange(front: false) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Delete", symbol: "trash") { [weak self] in self?.deleteSelection() })
        return menu
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        switch e.keyCode {
        case 51, 117: deleteSelection(); return
        case 53: escape(); return
        case 36, 76:
            if cropBox != nil { applyCrop() } else if let t = selected as? TextElement { beginTextEditing(t, checkpoint: true) }
            return
        case 123, 124, 125, 126:
            guard let sel = selected else { break }
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            let d: CGVector = [123: CGVector(dx: -step, dy: 0), 124: CGVector(dx: step, dy: 0),
                               125: CGVector(dx: 0, dy: step), 126: CGVector(dx: 0, dy: -step)][e.keyCode]!
            doc.checkpoint()
            sel.translate(by: d)
            needsDisplay = true
            return
        default:
            break
        }
        if flags.isEmpty, let ch = e.charactersIgnoringModifiers?.lowercased(), let tool = Tool.forShortcut(ch) {
            state.tool = tool
            return
        }
        super.keyDown(with: e)
    }

    private func escape() {
        if cropBox != nil { cancelCrop(); state.tool = .select }
        else if selected != nil { selected = nil }
        else { state.tool = .select }
    }

    // MARK: Commands

    func toolChanged() {
        endTextEditing()
        if state.tool != .crop { cancelCrop() }
        if let sel = selected, state.tool != .select, sel.kind != state.tool { selected = nil }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func deleteSelection() {
        guard let sel = selected else { return }
        endTextEditing()
        doc.checkpoint()
        doc.elements.removeAll { $0 === sel }
        selected = nil
    }

    func duplicateSelection() {
        guard let sel = selected else { return }
        doc.checkpoint()
        let copy = sel.copy()
        copy.translate(by: CGVector(dx: 12, dy: 12))
        doc.elements.append(copy)
        selected = copy
    }

    func arrange(front: Bool) {
        guard let sel = selected, let i = doc.elements.firstIndex(where: { $0 === sel }) else { return }
        doc.checkpoint()
        doc.elements.remove(at: i)
        if front { doc.elements.append(sel) } else { doc.elements.insert(sel, at: 0) }
        needsDisplay = true
    }

    func applyStyle(_ style: Style, to el: Element) {
        if el !== lastStyleTarget || Date().timeIntervalSince(lastStyleCheckpoint) > 1 {
            doc.checkpoint()
        }
        lastStyleTarget = el
        lastStyleCheckpoint = Date()
        el.style = style
        if el === editingText, let tv = textView, let t = editingText {
            tv.font = t.font(zoom: zoom)
            tv.textColor = t.textColor
        }
        needsDisplay = true
    }

    func clearSelection() { selected = nil }

    /// ⌘C on the canvas copies the whole (annotated) image.
    @objc func copy(_ sender: Any?) { state.controller?.perform(.copy) }
    @objc func delete(_ sender: Any?) { deleteSelection() }

    func applyCrop() {
        guard let box = cropBox else { return }
        let r = box.rect.intersection(doc.bounds)
        guard r.width >= 1, r.height >= 1 else { cancelCrop(); return }
        doc.checkpoint()
        doc.crop(to: r)
        cropBox = nil
        state.cropActive = false
        state.tool = .select
        updateSize()
    }

    func cancelCrop() {
        cropBox = nil
        state.cropActive = false
        needsDisplay = true
    }

    /// After undo/redo/effects the element objects are replaced.
    func documentReplaced() {
        endTextEditing()
        selected = nil
        updateSize()
    }

    // MARK: Text editing

    func beginTextEditing(_ t: TextElement, checkpoint: Bool) {
        endTextEditing()
        if checkpoint { doc.checkpoint() }
        selected = t
        editingText = t
        t.isEditing = true
        let tv = NSTextView(frame: viewRect(t.textRect))
        tv.string = t.text
        tv.font = t.font(zoom: zoom)
        tv.textColor = t.textColor
        tv.insertionPointColor = t.textColor
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isVerticallyResizable = false
        tv.delegate = self
        addSubview(tv)
        textView = tv
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    func endTextEditing() {
        guard let tv = textView, let t = editingText else { return }
        t.text = tv.string
        t.isEditing = false
        tv.removeFromSuperview()
        textView = nil
        editingText = nil
        if t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            doc.elements.removeAll { $0 === t }
            if selected === t { selected = nil }
        }
        doc.changed()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func positionTextView() {
        guard let tv = textView, let t = editingText else { return }
        tv.frame = viewRect(t.textRect)
        tv.font = t.font(zoom: zoom)
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = textView, let t = editingText, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let needed = lm.usedRect(for: tc).height / zoom + t.textInset.height * 2 + 2
        if needed > t.rect.height {
            t.p2.y = t.p1.y + needed
            positionTextView()
            needsDisplay = true
        }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(cancelOperation(_:)) {
            endTextEditing()
            return true
        }
        return false
    }
}
