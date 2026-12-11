import AppKit
import SwiftUI

enum EditorCommand {
    case save, saveAs, copy, print, share, openExternal
    case undo, redo, delete, duplicate, bringToFront, sendToBack
    case effect(ImageEffect)
    case zoomIn, zoomOut, actualSize, zoomToFit
    case applyCrop, cancelCrop
}

struct EditorView: View {
    @ObservedObject var state: EditorState
    let scrollView: NSScrollView

    var body: some View {
        VStack(spacing: 0) {
            ActionBar(state: state)
            Divider()
            PropertyBar(state: state)
            Divider()
            HStack(spacing: 0) {
                ToolPalette(state: state)
                Divider()
                ScrollViewHost(scrollView: scrollView)
            }
            Divider()
            StatusBar(state: state)
        }
    }
}

private struct ScrollViewHost: NSViewRepresentable {
    let scrollView: NSScrollView
    func makeNSView(context: Context) -> NSScrollView { scrollView }
    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

private struct BarButton: View {
    let title: String
    let symbol: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .frame(width: 28, height: 24)
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(title)
    }
}

private struct ActionBar: View {
    @ObservedObject var state: EditorState

    private func run(_ c: EditorCommand) { state.controller?.perform(c) }

    var body: some View {
        HStack(spacing: 2) {
            BarButton(title: "Save (⌘S)", symbol: "square.and.arrow.down") { run(.save) }
            BarButton(title: "Save As… (⇧⌘S)", symbol: "square.and.arrow.down.on.square") { run(.saveAs) }
            BarButton(title: "Copy Image to Clipboard (⇧⌘C)", symbol: "doc.on.clipboard") { run(.copy) }
            BarButton(title: "Print… (⌘P)", symbol: "printer") { run(.print) }
            BarButton(title: "Share…", symbol: "square.and.arrow.up") { run(.share) }
            BarButton(title: "Open in Default App", symbol: "arrow.up.forward.app") { run(.openExternal) }
            Divider().frame(height: 20).padding(.horizontal, 6)
            BarButton(title: "Undo (⌘Z)", symbol: "arrow.uturn.backward", enabled: state.canUndo) { run(.undo) }
            BarButton(title: "Redo (⇧⌘Z)", symbol: "arrow.uturn.forward", enabled: state.canRedo) { run(.redo) }
            Divider().frame(height: 20).padding(.horizontal, 6)
            BarButton(title: "Delete (⌫)", symbol: "trash", enabled: state.selectionKind != nil) { run(.delete) }
            BarButton(title: "Duplicate (⌘D)", symbol: "plus.square.on.square", enabled: state.selectionKind != nil) { run(.duplicate) }
            BarButton(title: "Bring to Front", symbol: "square.3.layers.3d.top.filled", enabled: state.selectionKind != nil) { run(.bringToFront) }
            BarButton(title: "Send to Back", symbol: "square.3.layers.3d.bottom.filled", enabled: state.selectionKind != nil) { run(.sendToBack) }
            Divider().frame(height: 20).padding(.horizontal, 6)
            Menu {
                ForEach(ImageEffect.allCases) { effect in
                    Button { run(.effect(effect)) } label: { Label(effect.title, systemImage: effect.symbol) }
                }
            } label: {
                Label("Effects", systemImage: "wand.and.stars")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Apply an effect to the whole image (annotations are merged into the image)")
            Spacer()
            Menu {
                Button("Zoom In (⌘+)") { run(.zoomIn) }
                Button("Zoom Out (⌘−)") { run(.zoomOut) }
                Button("Actual Size (⌘0)") { run(.actualSize) }
                Button("Zoom to Fit (⌘9)") { run(.zoomToFit) }
            } label: {
                Text("\(Int((state.zoom * 100).rounded())) %").monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
    }
}

private struct ToolPalette: View {
    @ObservedObject var state: EditorState

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Tool.allCases) { tool in
                Button { state.tool = tool } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 15))
                        .frame(width: 32, height: 30)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(state.tool == tool ? Color.accentColor.opacity(0.25) : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(tool.title) (\(tool.shortcut.uppercased()))")
                if tool == .select || tool == .counter { Divider().frame(width: 28) }
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(width: 46)
    }
}

private struct PropertyBar: View {
    @ObservedObject var state: EditorState

    private let widths: [CGFloat] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 20]
    private let fontSizes: [CGFloat] = [10, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48, 64, 72]
    private let strengths: [CGFloat] = [3, 5, 8, 10, 14, 20, 30]

    var body: some View {
        let kind = state.propertyKind
        let props = kind.props
        HStack(spacing: 16) {
            if kind == .crop {
                Text(state.cropActive ? "Drag the handles to adjust." : "Drag over the image to select the area to keep.")
                    .foregroundStyle(.secondary)
                Button("Apply Crop") { state.controller?.perform(.applyCrop) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!state.cropActive)
                Button("Cancel") { state.controller?.perform(.cancelCrop) }
                    .disabled(!state.cropActive)
            } else if props.isEmpty {
                Text("Select an element to edit it, or pick a tool on the left.").foregroundStyle(.secondary)
            } else {
                Text(kind.title).font(.headline)
                if props.contains(.lineColor) {
                    ColorPicker(kind.lineColorLabel, selection: state.binding(\.lineColor), supportsOpacity: true)
                }
                if props.contains(.fillColor) {
                    ColorPicker(kind.fillColorLabel, selection: state.binding(\.fillColor), supportsOpacity: true)
                }
                if props.contains(.lineWidth) {
                    Picker("Width", selection: state.binding(\.lineWidth)) {
                        ForEach(widths, id: \.self) { Text("\(Int($0)) pt").tag($0) }
                    }
                    .fixedSize()
                }
                if props.contains(.arrows) {
                    Picker("Heads", selection: state.binding(\.arrowHeads)) {
                        ForEach(ArrowHeads.allCases) { Image(systemName: $0.symbol).tag($0).help($0.rawValue.capitalized) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if props.contains(.font) {
                    Picker("Size", selection: state.binding(\.fontSize)) {
                        ForEach(fontSizes, id: \.self) { Text("\(Int($0))").tag($0) }
                    }
                    .fixedSize()
                    Toggle("Bold", isOn: state.binding(\.bold))
                }
                if props.contains(.highlight) {
                    Picker("Mode", selection: state.binding(\.highlight)) {
                        ForEach(HighlightMode.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                if props.contains(.obfuscate) {
                    Picker("Mode", selection: state.binding(\.obfuscate)) {
                        ForEach(ObfuscateMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    Picker("Strength", selection: state.binding(\.strength)) {
                        ForEach(strengths, id: \.self) { Text("\(Int($0))").tag($0) }
                    }
                    .fixedSize()
                }
                if props.contains(.shadow) {
                    Toggle("Shadow", isOn: state.binding(\.shadow))
                }
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 36)
    }
}

private struct StatusBar: View {
    @ObservedObject var state: EditorState

    private var hint: String {
        switch state.tool {
        case .select: return "Click to select · drag to move · double-click text to edit · arrows nudge · ⌫ delete"
        case .crop: return "↩ apply · esc cancel"
        case .counter: return "Click to place numbered markers"
        case .text, .bubble: return "Drag a box or click · esc ends editing"
        default: return "Drag to draw · ⇧ constrains · handles resize"
        }
    }

    var body: some View {
        HStack {
            Text("\(Int(state.pixelSize.width)) × \(Int(state.pixelSize.height)) px").monospacedDigit()
            Spacer()
            Text(hint).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .frame(height: 22)
    }
}
