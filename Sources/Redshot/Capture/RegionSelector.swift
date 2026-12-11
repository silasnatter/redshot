import AppKit

/// Greenshot-style interactive capture: the screen is frozen, windows are highlighted
/// under the mouse (click = capture window), dragging selects a region.
/// Keys: Esc cancel · Space toggle window detection · Z toggle magnifier · arrows move pointer · ↩ capture window.
@MainActor
final class RegionSelector {
    enum Outcome {
        case selected(rect: CGRect, title: String)
        case cancelled
    }

    private static var current: RegionSelector?

    let shots: [ScreenShot]
    let windows: [WindowInfo]
    private let completion: (Outcome) -> Void
    private var overlays: [OverlayWindow] = []

    // Shared state (global Cocoa coordinates)
    private(set) var mouse: CGPoint = NSEvent.mouseLocation
    private(set) var dragStart: CGPoint?
    private(set) var isDragging = false
    private(set) var windowDetection = true
    private(set) var hovered: WindowInfo?
    var showMagnifier = Prefs.shared.showMagnifier

    private var unionFrame: CGRect { shots.reduce(CGRect.null) { $0.union($1.frame) } }

    static func run(shots: [ScreenShot], windows: [WindowInfo], completion: @escaping (Outcome) -> Void) {
        current?.finish(.cancelled)
        let selector = RegionSelector(shots: shots, windows: windows, completion: completion)
        current = selector
        selector.begin()
    }

    private init(shots: [ScreenShot], windows: [WindowInfo], completion: @escaping (Outcome) -> Void) {
        self.shots = shots
        self.windows = windows
        self.completion = completion
    }

    private func begin() {
        for shot in shots {
            let w = OverlayWindow(shot: shot, selector: self)
            overlays.append(w)
            w.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
        let key = overlays.first { $0.shot.frame.contains(mouse) } ?? overlays.first
        key?.makeKey()
        NSCursor.crosshair.set()
        updateHover()
        redraw()
    }

    private var finished = false

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        // AppKit may keep the windows alive a little longer and still deliver mouse events:
        // disconnect them from this selector before letting go.
        for o in overlays { o.tearDown() }
        overlays.removeAll()
        RegionSelector.current = nil
        NSCursor.arrow.set()
        // Let the overlay disappear before anything else happens.
        DispatchQueue.main.async { self.completion(outcome) }
    }

    // MARK: State

    var selectionRect: CGRect? {
        guard isDragging, let start = dragStart else { return nil }
        let r = CGRect(x: min(start.x, mouse.x), y: min(start.y, mouse.y),
                       width: abs(mouse.x - start.x), height: abs(mouse.y - start.y))
        return r.intersection(unionFrame)
    }

    /// The rect currently "lit": selection, or hovered window.
    var highlightRect: CGRect? {
        if let s = selectionRect { return s }
        if windowDetection, !isDragging, let h = hovered { return h.frame }
        return nil
    }

    private func clampToScreens(_ p: CGPoint) -> CGPoint {
        let u = unionFrame
        return CGPoint(x: min(max(p.x, u.minX), u.maxX), y: min(max(p.y, u.minY), u.maxY))
    }

    private func updateHover() {
        hovered = windows.first { $0.frame.contains(mouse) }
    }

    private func redraw() {
        for o in overlays { o.overlayView.needsDisplay = true }
    }

    // MARK: Events (global points)

    func mouseMoved(to p: CGPoint) {
        mouse = clampToScreens(p)
        updateHover()
        redraw()
    }

    func mouseDown(at p: CGPoint) {
        mouse = clampToScreens(p)
        dragStart = mouse
        isDragging = false
        redraw()
    }

    func mouseDragged(to p: CGPoint) {
        mouse = clampToScreens(p)
        if let s = dragStart, !isDragging, hypot(mouse.x - s.x, mouse.y - s.y) > 3 {
            isDragging = true
        }
        redraw()
    }

    func mouseUp(at p: CGPoint) {
        mouse = clampToScreens(p)
        defer { dragStart = nil; isDragging = false }
        if isDragging, let r = selectionRect?.integral, r.width >= 2, r.height >= 2 {
            finish(.selected(rect: r, title: titleForRegion(r)))
        } else if windowDetection, let h = hovered {
            captureHovered(h)
        } else {
            redraw()
        }
    }

    private func captureHovered(_ h: WindowInfo) {
        let r = h.frame.intersection(unionFrame)
        guard !r.isEmpty else { return }
        finish(.selected(rect: r, title: h.displayTitle))
    }

    private func titleForRegion(_ r: CGRect) -> String {
        let center = CGPoint(x: r.midX, y: r.midY)
        return windows.first { $0.frame.contains(center) }?.displayTitle ?? "Region"
    }

    func keyDown(_ event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: finish(.cancelled) // Esc
        case 49: // Space
            windowDetection.toggle()
            redraw()
        case 36, 76: // Return
            if let h = hovered, windowDetection { captureHovered(h) }
        case 123: moveMouse(dx: -step, dy: 0)
        case 124: moveMouse(dx: step, dy: 0)
        case 125: moveMouse(dx: 0, dy: -step)
        case 126: moveMouse(dx: 0, dy: step)
        default:
            if event.charactersIgnoringModifiers?.lowercased() == "z" {
                showMagnifier.toggle()
                redraw()
            }
        }
    }

    func cancel() { finish(.cancelled) }

    private func moveMouse(dx: CGFloat, dy: CGFloat) {
        let p = clampToScreens(CGPoint(x: mouse.x + dx, y: mouse.y + dy))
        CGWarpMouseCursorPosition(Geometry.quartzPoint(fromCocoa: p))
        if dragStart != nil { mouseDragged(to: p) } else { mouseMoved(to: p) }
    }
}

// MARK: - Overlay window per screen

@MainActor
final class OverlayWindow: NSWindow {
    let shot: ScreenShot
    let overlayView: OverlayView

    init(shot: ScreenShot, selector: RegionSelector) {
        self.shot = shot
        overlayView = OverlayView(shot: shot, selector: selector)
        super.init(contentRect: shot.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(shot.frame, display: false)

        let container = NSView(frame: NSRect(origin: .zero, size: shot.frame.size))
        container.wantsLayer = true
        container.layer?.contents = shot.image
        container.layer?.contentsGravity = .resize
        overlayView.frame = container.bounds
        overlayView.autoresizingMask = [.width, .height]
        container.addSubview(overlayView)
        contentView = container
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func tearDown() {
        overlayView.detach()
        ignoresMouseEvents = true
        orderOut(nil)
        close()
    }
}

@MainActor
final class OverlayView: NSView {
    let shot: ScreenShot
    private weak var selector: RegionSelector?
    private let accent = NSColor(srgbRed: 0.95, green: 0.2, blue: 0.2, alpha: 1)

    init(shot: ScreenShot, selector: RegionSelector) {
        self.shot = shot
        self.selector = selector
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func detach() {
        selector = nil
        trackingAreas.forEach(removeTrackingArea)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard selector != nil else { return }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    private func globalPoint(_ e: NSEvent) -> CGPoint {
        guard let w = window else { return .zero }
        return w.convertToScreen(NSRect(origin: e.locationInWindow, size: .zero)).origin
    }

    override func mouseMoved(with e: NSEvent) {
        guard let selector else { return }
        if window?.isKeyWindow == false { window?.makeKey() }
        NSCursor.crosshair.set()
        selector.mouseMoved(to: globalPoint(e))
    }
    override func mouseDown(with e: NSEvent) { selector?.mouseDown(at: globalPoint(e)) }
    override func mouseDragged(with e: NSEvent) { selector?.mouseDragged(to: globalPoint(e)) }
    override func mouseUp(with e: NSEvent) { selector?.mouseUp(at: globalPoint(e)) }
    override func rightMouseDown(with e: NSEvent) { selector?.cancel() }
    override func keyDown(with e: NSEvent) { selector?.keyDown(e) }

    // MARK: Drawing

    private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -shot.frame.minX, dy: -shot.frame.minY) }
    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - shot.frame.minX, y: p.y - shot.frame.minY) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let selector else { return }

        // Dim everything except the highlighted rect.
        let hole = selector.highlightRect.map(local)
        let dim = CGMutablePath()
        dim.addRect(bounds)
        if let hole { dim.addRect(hole) }
        ctx.addPath(dim)
        ctx.setFillColor(NSColor.black.withAlphaComponent(selector.highlightRect == nil ? 0.25 : 0.45).cgColor)
        ctx.fillPath(using: .evenOdd)

        if let hole, hole.intersects(bounds) {
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(hole.insetBy(dx: -1, dy: -1))
        }

        let mouse = local(selector.mouse)
        let mouseHere = bounds.contains(mouse)

        // Crosshair lines.
        if mouseHere {
            ctx.setStrokeColor(accent.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.move(to: CGPoint(x: 0, y: mouse.y.rounded() + 0.5))
            ctx.addLine(to: CGPoint(x: bounds.maxX, y: mouse.y.rounded() + 0.5))
            ctx.move(to: CGPoint(x: mouse.x.rounded() + 0.5, y: 0))
            ctx.addLine(to: CGPoint(x: mouse.x.rounded() + 0.5, y: bounds.maxY))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }

        // Size / window label.
        if let sel = selector.selectionRect, let hole, hole.intersects(bounds) {
            let px = "\(Int((sel.width * shot.scale).rounded())) × \(Int((sel.height * shot.scale).rounded()))"
            drawLabel(px, near: hole, ctx: ctx)
        } else if selector.windowDetection, let h = selector.hovered, let hole, hole.intersects(bounds), mouseHere {
            drawLabel(h.displayTitle, near: hole, ctx: ctx)
        }

        if mouseHere && selector.showMagnifier { drawMagnifier(at: mouse, ctx: ctx) }

        if mouseHere && selector.selectionRect == nil {
            let hint = selector.windowDetection
                ? "Drag to select a region · click a window to capture it · Space: window detection off · Esc: cancel"
                : "Drag to select a region · Space: window detection on · Esc: cancel"
            drawHint(hint, ctx: ctx)
        }
    }

    private func labelAttributes(size: CGFloat = 12) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white]
    }

    private func drawLabel(_ text: String, near rect: CGRect, ctx: CGContext) {
        let str = NSAttributedString(string: text, attributes: labelAttributes())
        let size = str.size()
        var box = CGRect(x: rect.minX, y: rect.minY - size.height - 12, width: min(size.width + 14, 420), height: size.height + 6)
        if box.minY < bounds.minY + 4 { box.origin.y = rect.minY + 6 }
        box.origin.x = min(max(box.minX, 4), bounds.maxX - box.width - 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        str.draw(with: box.insetBy(dx: 7, dy: 3), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func drawHint(_ text: String, ctx: CGContext) {
        let str = NSAttributedString(string: text, attributes: labelAttributes(size: 12))
        let size = str.size()
        let box = CGRect(x: bounds.midX - size.width / 2 - 12, y: bounds.minY + 40, width: size.width + 24, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8).fill()
        str.draw(at: CGPoint(x: box.minX + 12, y: box.minY + 6))
    }

    private func drawMagnifier(at mouse: CGPoint, ctx: CGContext) {
        guard selector != nil else { return }
        let boxSize: CGFloat = 132
        let zoom: CGFloat = 8
        var box = CGRect(x: mouse.x + 24, y: mouse.y - boxSize - 24, width: boxSize, height: boxSize)
        if box.maxX > bounds.maxX - 4 { box.origin.x = mouse.x - boxSize - 24 }
        if box.minY < bounds.minY + 24 { box.origin.y = mouse.y + 24 }

        // Source rect in image pixels (top-left origin).
        let s = shot.scale
        let srcPts = boxSize / zoom
        let px = mouse.x * s, py = (bounds.height - mouse.y) * s
        let src = CGRect(x: (px - srcPts * s / 2).rounded(.down), y: (py - srcPts * s / 2).rounded(.down),
                         width: (srcPts * s).rounded(), height: (srcPts * s).rounded())

        ctx.saveGState()
        let clip = CGPath(roundedRect: box, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.addPath(clip)
        ctx.clip()
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(box)
        if let piece = shot.image.cropping(to: src) {
            ctx.interpolationQuality = .none
            // Keep the pixel under the cursor centred even when the crop hit an edge.
            let w = CGFloat(piece.width) / s * zoom, h = CGFloat(piece.height) / s * zoom
            var dest = CGRect(x: box.minX, y: box.maxY - h, width: w, height: h)
            if src.minX < 0 { dest.origin.x = box.maxX - w }
            if src.minY < 0 { dest.origin.y = box.minY }
            ctx.draw(piece, in: dest)
        }
        // Centre pixel marker.
        let cell = zoom
        let center = CGRect(x: box.midX - cell / 2, y: box.midY - cell / 2, width: cell, height: cell)
        ctx.setStrokeColor(accent.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(center)
        ctx.setStrokeColor(accent.withAlphaComponent(0.5).cgColor)
        ctx.move(to: CGPoint(x: box.minX, y: box.midY)); ctx.addLine(to: CGPoint(x: center.minX, y: box.midY))
        ctx.move(to: CGPoint(x: center.maxX, y: box.midY)); ctx.addLine(to: CGPoint(x: box.maxX, y: box.midY))
        ctx.move(to: CGPoint(x: box.midX, y: box.minY)); ctx.addLine(to: CGPoint(x: box.midX, y: center.minY))
        ctx.move(to: CGPoint(x: box.midX, y: center.maxY)); ctx.addLine(to: CGPoint(x: box.midX, y: box.maxY))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.addPath(clip)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(2)
        ctx.strokePath()

        // Coordinates.
        let coords = "\(Int(px)), \(Int(py))"
        let str = NSAttributedString(string: coords, attributes: labelAttributes(size: 11))
        let size = str.size()
        let label = CGRect(x: box.midX - size.width / 2 - 6, y: box.minY - size.height - 8, width: size.width + 12, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: label, xRadius: 4, yRadius: 4).fill()
        str.draw(at: CGPoint(x: label.minX + 6, y: label.minY + 2))
    }
}
