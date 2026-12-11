import AppKit
import SwiftUI

/// UI state shared between the SwiftUI chrome and the AppKit canvas.
@MainActor
final class EditorState: ObservableObject {
    @Published var tool: Tool = .select {
        didSet {
            guard oldValue != tool else { return }
            style = styles[tool] ?? Style.defaults(for: tool)
            canvas?.toolChanged()
        }
    }

    /// Style shown in the property bar (of the selection, or of the current tool).
    @Published var style = Style()
    @Published var selectionKind: Tool?
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var imageSize = CGSize.zero
    @Published var pixelSize = CGSize.zero
    @Published var zoom: CGFloat = 1
    @Published var cropActive = false

    /// Each tool remembers its own properties (like Greenshot).
    private var styles: [Tool: Style] = [:]
    weak var canvas: CanvasView?
    weak var controller: EditorWindowController?

    init() {
        for t in Tool.allCases { styles[t] = Style.defaults(for: t) }
    }

    /// Which tool's properties the property bar shows.
    var propertyKind: Tool { selectionKind ?? tool }

    func updateStyle(_ mutate: (inout Style) -> Void) {
        mutate(&style)
        if let el = canvas?.selected {
            canvas?.applyStyle(style, to: el)
            styles[el.kind] = style
        } else {
            styles[tool] = style
        }
    }

    func selectionChanged(_ el: Element?) {
        selectionKind = el?.kind
        if let el {
            style = el.style
        } else {
            style = styles[tool] ?? Style.defaults(for: tool)
        }
    }

    func documentChanged(_ doc: EditorDocument) {
        canUndo = doc.canUndo
        canRedo = doc.canRedo
        imageSize = doc.size
        pixelSize = CGSize(width: doc.base.width, height: doc.base.height)
    }

    func binding<T>(_ keyPath: WritableKeyPath<Style, T>) -> Binding<T> {
        Binding(get: { self.style[keyPath: keyPath] }, set: { v in self.updateStyle { $0[keyPath: keyPath] = v } })
    }
}
