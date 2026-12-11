import AppKit
import SwiftUI

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [EditorWindowController] = []

    let doc: EditorDocument
    let state = EditorState()
    let canvas: CanvasView
    let scrollView: NSScrollView

    static func open(_ capture: Capture, fileURL: URL? = nil) {
        let controller = EditorWindowController(capture: capture, fileURL: fileURL)
        open.append(controller)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.window?.makeFirstResponder(controller.canvas)
        DispatchQueue.main.async { controller.zoomToFit(onlyShrink: true) }
    }

    init(capture: Capture, fileURL: URL?) {
        doc = EditorDocument(image: capture.image, scale: capture.scale, title: capture.title)
        doc.date = capture.date
        doc.fileURL = fileURL
        canvas = CanvasView(doc: doc, state: state)

        scrollView = NSScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .underPageBackgroundColor

        let hosting = NSHostingController(rootView: EditorView(state: state, scrollView: scrollView))
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 420)

        super.init(window: window)
        window.delegate = self
        state.canvas = canvas
        state.controller = self
        doc.onChange = { [weak self] in self?.documentChanged() }
        state.documentChanged(doc)
        updateTitle()

        // Size the window around the image, within the screen.
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let chrome = CGSize(width: 50, height: 100)
        let w = min(max(doc.size.width + chrome.width + 20, 820), visible.width * 0.9)
        let h = min(max(doc.size.height + chrome.height + 20, 480), visible.height * 0.9)
        window.setContentSize(NSSize(width: w, height: h))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func documentChanged() {
        state.documentChanged(doc)
        window?.isDocumentEdited = doc.dirty
    }

    private func updateTitle() {
        if let url = doc.fileURL {
            window?.title = url.lastPathComponent
            window?.representedURL = url
        } else {
            window?.title = "Redshot – \(doc.title)"
        }
        window?.isDocumentEdited = doc.dirty
    }

    private func currentCapture() -> Capture? {
        canvas.endTextEditing()
        return doc.renderCapture()
    }

    // MARK: Commands

    func perform(_ command: EditorCommand) {
        switch command {
        case .save: save()
        case .saveAs: saveAs()
        case .copy:
            guard let cap = currentCapture() else { return }
            Output.copyToClipboard(cap)
            Toast.show("Copied to clipboard", subtitle: doc.title, image: cap.nsImage)
        case .print:
            if let cap = currentCapture() { Output.print(cap, window: window) }
        case .share: share()
        case .openExternal:
            if let cap = currentCapture() { Output.openExternally(cap) }
        case .undo:
            canvas.endTextEditing()
            doc.undo()
            canvas.documentReplaced()
        case .redo:
            canvas.endTextEditing()
            doc.redo()
            canvas.documentReplaced()
        case .delete: canvas.deleteSelection()
        case .duplicate: canvas.duplicateSelection()
        case .bringToFront: canvas.arrange(front: true)
        case .sendToBack: canvas.arrange(front: false)
        case .effect(let effect): apply(effect)
        case .zoomIn: canvas.zoom *= 1.25
        case .zoomOut: canvas.zoom /= 1.25
        case .actualSize: canvas.zoom = 1
        case .zoomToFit: zoomToFit(onlyShrink: false)
        case .applyCrop: canvas.applyCrop()
        case .cancelCrop:
            canvas.cancelCrop()
            state.tool = .select
        }
    }

    private func apply(_ effect: ImageEffect) {
        canvas.endTextEditing()
        doc.checkpoint()
        doc.flatten()
        let style = state.style
        guard let result = effect.apply(to: doc.base, scale: doc.scale, color: style.lineColor, width: style.lineWidth) else {
            doc.undo()
            NSSound.beep()
            return
        }
        doc.replaceBase(result)
        doc.changed()
        canvas.documentReplaced()
    }

    func zoomToFit(onlyShrink: Bool) {
        let available = scrollView.contentSize
        guard doc.size.width > 0, doc.size.height > 0, available.width > 0 else { return }
        var z = min((available.width - 20) / doc.size.width, (available.height - 20) / doc.size.height)
        if onlyShrink { z = min(z, 1) }
        canvas.zoom = max(z, 0.05)
    }

    private func save() {
        guard let cap = currentCapture() else { return }
        do {
            let url: URL
            if let existing = doc.fileURL {
                try Output.write(cap, to: existing)
                url = existing
            } else {
                url = try Output.saveToOutputFolder(cap)
            }
            didSave(url, capture: cap)
        } catch {
            Output.showError(error)
        }
    }

    private func saveAs(then: ((Bool) -> Void)? = nil) {
        guard let cap = currentCapture() else { return }
        Output.saveAs(cap, window: window) { [weak self] url in
            if let url { self?.didSave(url, capture: cap) }
            then?(url != nil)
        }
    }

    private func didSave(_ url: URL, capture: Capture) {
        doc.fileURL = url
        doc.dirty = false
        updateTitle()
        Toast.show("Saved", subtitle: url.path(percentEncoded: false), image: capture.nsImage) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func share() {
        guard let cap = currentCapture(), let content = window?.contentView else { return }
        let picker = NSSharingServicePicker(items: [cap.nsImage])
        let anchor = NSRect(x: 150, y: content.isFlipped ? 4 : content.bounds.maxY - 34, width: 30, height: 30)
        picker.show(relativeTo: anchor, of: content, preferredEdge: .minY)
    }

    // MARK: Menu actions (responder chain)

    @objc func saveDocument(_ sender: Any?) { perform(.save) }
    @objc func saveDocumentAs(_ sender: Any?) { perform(.saveAs) }
    @objc func copyImage(_ sender: Any?) { perform(.copy) }
    @objc func printDocument(_ sender: Any?) { perform(.print) }
    @objc func editorUndo(_ sender: Any?) { perform(.undo) }
    @objc func editorRedo(_ sender: Any?) { perform(.redo) }
    @objc func duplicateElement(_ sender: Any?) { perform(.duplicate) }
    @objc func deleteElement(_ sender: Any?) { perform(.delete) }
    @objc func zoomIn(_ sender: Any?) { perform(.zoomIn) }
    @objc func zoomOut(_ sender: Any?) { perform(.zoomOut) }
    @objc func actualSize(_ sender: Any?) { perform(.actualSize) }
    @objc func zoomToFitAction(_ sender: Any?) { perform(.zoomToFit) }

    // MARK: Window delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.endTextEditing()
        guard doc.dirty, doc.canUndo else { return true }
        let alert = NSAlert()
        alert.messageText = "Save the changes to this screenshot?"
        alert.informativeText = "Your annotations will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if self.doc.fileURL == nil {
                    self.saveAs { ok in if ok { sender.close() } }
                } else {
                    self.save()
                    sender.close()
                }
            case .alertSecondButtonReturn:
                self.doc.dirty = false
                sender.close()
            default:
                break
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        EditorWindowController.open.removeAll { $0 === self }
        if EditorWindowController.open.isEmpty {
            DispatchQueue.main.async {
                if EditorWindowController.open.isEmpty { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }
}
