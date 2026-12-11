import AppKit

/// Small HUD notification in the top-right corner (no notification permission needed).
@MainActor
final class Toast {
    private static var visible: [NSPanel] = []

    static func show(_ title: String, subtitle: String? = nil, image: NSImage? = nil, onClick: (() -> Void)? = nil) {
        guard Prefs.shared.showToast else { return }
        let width: CGFloat = 330, height: CGFloat = 72
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let offset = CGFloat(visible.count) * (height + 10)
        let frame = CGRect(x: screen.visibleFrame.maxX - width - 16,
                           y: screen.visibleFrame.maxY - height - 16 - offset, width: width, height: height)

        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        let content = ToastView(frame: NSRect(origin: .zero, size: frame.size))
        content.onClick = {
            onClick?()
            dismiss(panel)
        }
        content.material = .hudWindow
        content.blendingMode = .behindWindow
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 12
        content.layer?.masksToBounds = true

        let imageView = NSImageView(frame: NSRect(x: 12, y: 10, width: 68, height: 52))
        imageView.image = image ?? NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 4
        content.addSubview(imageView)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: 13)
        titleLabel.textColor = .white
        titleLabel.frame = NSRect(x: 92, y: subtitle == nil ? 26 : 38, width: width - 104, height: 18)
        titleLabel.lineBreakMode = .byTruncatingTail
        content.addSubview(titleLabel)

        if let subtitle {
            let sub = NSTextField(labelWithString: subtitle)
            sub.font = .systemFont(ofSize: 11)
            sub.textColor = NSColor.white.withAlphaComponent(0.75)
            sub.frame = NSRect(x: 92, y: 14, width: width - 104, height: 18)
            sub.lineBreakMode = .byTruncatingMiddle
            content.addSubview(sub)
        }

        panel.contentView = content
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        visible.append(panel)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { dismiss(panel) }
    }

    private static func dismiss(_ panel: NSPanel) {
        guard visible.contains(panel) else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                visible.removeAll { $0 === panel }
            }
        })
    }
}

private final class ToastView: NSVisualEffectView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
