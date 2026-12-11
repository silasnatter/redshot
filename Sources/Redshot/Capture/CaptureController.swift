import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// NSMenuItem with a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}

@MainActor
final class CaptureController {
    static let shared = CaptureController()
    private var busy = false

    func perform(_ action: HotKeyAction) {
        switch action {
        case .region: captureRegion()
        case .lastRegion: captureLastRegion()
        case .window: captureActiveWindow()
        case .fullScreen: captureFullScreen()
        }
    }

    // MARK: Capture modes

    func captureRegion() {
        guard start() else { return }
        Task {
            do {
                let shots = try await ScreenCapturer.captureScreens()
                let windows = ScreenCapturer.windowList()
                RegionSelector.run(shots: shots, windows: windows) { [weak self] outcome in
                    self?.busy = false
                    guard case let .selected(rect, title) = outcome,
                          let capture = ScreenCapturer.compose(rect: rect, from: shots, title: title) else { return }
                    Prefs.shared.lastRegion = rect
                    self?.deliver(capture)
                }
            } catch {
                busy = false
                handle(error)
            }
        }
    }

    func captureLastRegion() {
        guard let rect = Prefs.shared.lastRegion else {
            captureRegion()
            return
        }
        guard start() else { return }
        Task {
            defer { busy = false }
            do {
                let shots = try await ScreenCapturer.captureScreens()
                if let capture = ScreenCapturer.compose(rect: rect, from: shots, title: "Region") {
                    deliver(capture)
                }
            } catch {
                handle(error)
            }
        }
    }

    /// nil = according to preferences (screen under mouse / all screens).
    func captureFullScreen(screen: NSScreen? = nil, allScreens: Bool? = nil) {
        guard start() else { return }
        let all = allScreens ?? (screen == nil && Prefs.shared.fullScreenMode == .allScreens)
        let target = screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        Task {
            defer { busy = false }
            do {
                if all {
                    let shots = try await ScreenCapturer.captureScreens()
                    let union = shots.reduce(CGRect.null) { $0.union($1.frame) }
                    if let capture = ScreenCapturer.compose(rect: union, from: shots, title: "Full Screen") { deliver(capture) }
                } else if let target {
                    let shots = try await ScreenCapturer.captureScreens([target])
                    if let shot = shots.first { deliver(Capture(image: shot.image, scale: shot.scale, title: target.localizedName)) }
                }
            } catch {
                handle(error)
            }
        }
    }

    func captureActiveWindow() {
        guard start() else { return }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windows = ScreenCapturer.windowList()
        guard let window = windows.first(where: { $0.pid == frontPID }) ?? windows.first else {
            busy = false
            NSSound.beep()
            return
        }
        Task {
            defer { busy = false }
            do {
                let (image, scale) = try await ScreenCapturer.captureWindow(id: window.id)
                deliver(Capture(image: image, scale: scale, title: window.displayTitle))
            } catch {
                // Fallback: cut the window out of a screen capture.
                if let shots = try? await ScreenCapturer.captureScreens(),
                   let capture = ScreenCapturer.compose(rect: window.frame, from: shots, title: window.displayTitle) {
                    deliver(capture)
                } else {
                    handle(error)
                }
            }
        }
    }

    func openFromClipboard() {
        guard let image = NSImage(pasteboard: NSPasteboard.general),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            NSSound.beep()
            Toast.show("No image on the clipboard")
            return
        }
        let scale = image.size.width > 0 ? CGFloat(cg.width) / image.size.width : 1
        EditorWindowController.open(Capture(image: cg, scale: max(scale, 1), title: "Clipboard"))
    }

    func openFromFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(openFile)
    }

    func openFile(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            Output.showError(NSError(domain: "Redshot", code: 2,
                                     userInfo: [NSLocalizedDescriptionKey: "“\(url.lastPathComponent)” is not a readable image."]))
            return
        }
        var scale: CGFloat = 1
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpi = props[kCGImagePropertyDPIWidth] as? Double, dpi >= 144 {
            scale = (dpi / 72).rounded()
        }
        EditorWindowController.open(Capture(image: image, scale: scale, title: url.deletingPathExtension().lastPathComponent),
                                    fileURL: url)
    }

    // MARK: Delivery

    private func start() -> Bool {
        // No CGPreflightScreenCaptureAccess() gate here: it keeps returning false until the app is
        // restarted, even right after the permission was granted. We just try, and only explain
        // the permission when ScreenCaptureKit actually refuses (see handle(_:)).
        guard !busy else { return false }
        busy = true
        return true
    }

    private var askedForPermission = false

    /// Shows the permission dialog for TCC refusals, a normal error alert otherwise.
    private func handle(_ error: Error) {
        let ns = error as NSError
        let declined = ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.userDeclined.rawValue
        if declined || !ScreenCapturer.hasPermission {
            requestPermission()
        } else {
            Output.showError(error)
        }
    }

    private func requestPermission() {
        if !askedForPermission {
            askedForPermission = true
            CGRequestScreenCaptureAccess()
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Redshot needs Screen Recording permission"
        alert.informativeText = "Allow Redshot under System Settings › Privacy & Security › Screen & System Audio Recording. If Redshot is already listed and enabled, remove it with the – button and add it again. Restart Redshot afterwards."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func deliver(_ capture: Capture) {
        CaptureSound.play()
        let destinations = Prefs.shared.destinations
        if destinations.contains(.picker) || destinations.isEmpty {
            showDestinationMenu(for: capture)
            return
        }
        var messages: [String] = []
        var savedURL: URL?
        if destinations.contains(.save) {
            do {
                savedURL = try Output.saveToOutputFolder(capture)
                messages.append("Saved")
            } catch {
                Output.showError(error)
            }
        }
        if destinations.contains(.clipboard) {
            Output.copyToClipboard(capture)
            messages.append("Copied to clipboard")
        }
        if destinations.contains(.editor) {
            EditorWindowController.open(capture, fileURL: savedURL)
        } else if !messages.isEmpty {
            notify(messages.joined(separator: " & "), capture: capture, url: savedURL)
        }
    }

    func notify(_ title: String, capture: Capture, url: URL?) {
        Toast.show(title, subtitle: url?.path(percentEncoded: false) ?? capture.title, image: capture.nsImage) {
            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    private func showDestinationMenu(for capture: Capture) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: "\(capture.image.width) × \(capture.image.height) px – \(capture.title)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Open in Editor", symbol: "pencil.and.outline") {
            EditorWindowController.open(capture)
        })
        menu.addItem(ActionMenuItem("Save to Output Folder", symbol: "square.and.arrow.down") { [weak self] in
            do {
                let url = try Output.saveToOutputFolder(capture)
                self?.notify("Saved", capture: capture, url: url)
            } catch { Output.showError(error) }
        })
        menu.addItem(ActionMenuItem("Save As…", symbol: "square.and.arrow.down.on.square") { [weak self] in
            Output.saveAs(capture, window: nil) { url in
                if let url { self?.notify("Saved", capture: capture, url: url) }
            }
        })
        menu.addItem(ActionMenuItem("Copy to Clipboard", symbol: "doc.on.clipboard") { [weak self] in
            Output.copyToClipboard(capture)
            self?.notify("Copied to clipboard", capture: capture, url: nil)
        })
        menu.addItem(ActionMenuItem("Open in Default App", symbol: "arrow.up.forward.app") {
            Output.openExternally(capture)
        })
        menu.addItem(ActionMenuItem("Print…", symbol: "printer") {
            Output.print(capture, window: nil)
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Discard", symbol: "xmark") {})

        NSApp.activate(ignoringOtherApps: true)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}
