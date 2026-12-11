import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let capture = CaptureController.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.statusIcon()
        statusItem.button?.toolTip = "Redshot"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()

        HotKeyManager.shared.handler = { [weak self] action in self?.capture.perform(action) }
        HotKeyManager.shared.registerAll()

        if !ScreenCapturer.hasPermission {
            CGRequestScreenCaptureAccess()
        }

        let region = Prefs.shared.hotKeys[.region]?.display ?? ""
        if !HotKeyManager.shared.failed.isEmpty {
            Toast.show("Some hotkeys are already in use",
                       subtitle: HotKeyManager.shared.failed.map(\.title).joined(separator: ", ") + " – change them in Settings")
        } else if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            Toast.show("Redshot is running", subtitle: "Press \(region) to capture a region")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { PreferencesWindowController.shared.show() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(capture.openFile)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Status menu

    static func statusIcon() -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(.init(paletteColors: [NSColor(srgbRed: 0.93, green: 0.2, blue: 0.2, alpha: 1)]))
        let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Redshot")?
            .withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func captureItem(_ title: String, symbol: String, action: HotKeyAction?, run: @escaping @MainActor @Sendable () -> Void) -> NSMenuItem {
        // Give the status menu time to disappear before the screen is frozen.
        let item = ActionMenuItem(title, symbol: symbol) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated { run() } }
        }
        if let action, let hk = Prefs.shared.hotKeys[action], let key = hk.menuKeyEquivalent {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = hk.flags
        }
        return item
    }

    func rebuildMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()
        let c = capture

        menu.addItem(captureItem("Capture Region", symbol: "rectangle.dashed", action: .region) { c.captureRegion() })
        menu.addItem(captureItem("Capture Last Region", symbol: "arrow.counterclockwise.square", action: .lastRegion) {
            c.captureLastRegion()
        })
        menu.addItem(captureItem("Capture Active Window", symbol: "macwindow", action: .window) { c.captureActiveWindow() })
        menu.addItem(captureItem("Capture Full Screen", symbol: "display", action: .fullScreen) { c.captureFullScreen() })

        if NSScreen.screens.count > 1 {
            let sub = NSMenu()
            sub.addItem(captureItem("All Screens", symbol: "display.2", action: nil) { c.captureFullScreen(allScreens: true) })
            sub.addItem(.separator())
            for screen in NSScreen.screens {
                sub.addItem(captureItem(screen.localizedName, symbol: "display", action: nil) {
                    c.captureFullScreen(screen: screen, allScreens: false)
                })
            }
            let item = NSMenuItem(title: "Capture Screen", action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: nil)
            item.submenu = sub
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Open Image from Clipboard", symbol: "doc.on.clipboard") { c.openFromClipboard() })
        menu.addItem(ActionMenuItem("Open Image from File…", symbol: "folder") { c.openFromFile() })
        menu.addItem(.separator())

        // Quick settings, like Greenshot's tray menu.
        let quick = NSMenu()
        let prefs = Prefs.shared
        for d in Destination.allCases {
            let item = ActionMenuItem(d.title) {
                if d == .picker {
                    prefs.destinations = prefs.destinations.contains(.picker) ? [.editor] : [.picker]
                } else {
                    prefs.destinations.remove(.picker)
                    if prefs.destinations.contains(d) { prefs.destinations.remove(d) } else { prefs.destinations.insert(d) }
                    if prefs.destinations.isEmpty { prefs.destinations = [.picker] }
                }
            }
            item.state = prefs.destinations.contains(d) ? .on : .off
            quick.addItem(item)
        }
        quick.addItem(.separator())
        let cursor = ActionMenuItem("Include Mouse Pointer") { prefs.captureCursor.toggle() }
        cursor.state = prefs.captureCursor ? .on : .off
        quick.addItem(cursor)
        let sound = ActionMenuItem("Play Camera Sound") { prefs.playSound.toggle() }
        sound.state = prefs.playSound ? .on : .off
        quick.addItem(sound)
        let quickItem = NSMenuItem(title: "Quick Settings", action: nil, keyEquivalent: "")
        quickItem.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        quickItem.submenu = quick
        menu.addItem(quickItem)

        menu.addItem(ActionMenuItem("Open Output Folder", symbol: "folder.badge.gearshape") {
            let url = URL(fileURLWithPath: (prefs.outputFolder as NSString).expandingTildeInPath, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            NSWorkspace.shared.open(url)
        })
        menu.addItem(ActionMenuItem("Settings…", symbol: "gearshape", key: ",") { PreferencesWindowController.shared.show() })
        menu.addItem(ActionMenuItem("About Redshot", symbol: "info.circle") { Self.showAbout() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit Redshot", symbol: "power", key: "q") { NSApp.terminate(nil) })
    }

    static func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "A screenshot tool for macOS inspired by Greenshot.\nRegion, window and full screen capture with an annotation editor.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // MARK: Main menu (visible while an editor window is open)

    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(ActionMenuItem("About Redshot") { Self.showAbout() })
        appMenu.addItem(.separator())
        appMenu.addItem(ActionMenuItem("Settings…", key: ",") { PreferencesWindowController.shared.show() })
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Redshot", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Redshot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        addSubmenu(appMenu, title: "Redshot", to: main)

        let file = NSMenu(title: "File")
        file.addItem(ActionMenuItem("Capture Region") { [weak self] in self?.capture.captureRegion() })
        file.addItem(ActionMenuItem("Open Image…", key: "o") { [weak self] in self?.capture.openFromFile() })
        file.addItem(.separator())
        file.addItem(withTitle: "Save", action: #selector(EditorWindowController.saveDocument(_:)), keyEquivalent: "s")
        let saveAs = file.addItem(withTitle: "Save As…", action: #selector(EditorWindowController.saveDocumentAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        let copy = file.addItem(withTitle: "Copy Image to Clipboard", action: #selector(EditorWindowController.copyImage(_:)), keyEquivalent: "c")
        copy.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(withTitle: "Print…", action: #selector(EditorWindowController.printDocument(_:)), keyEquivalent: "p")
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        addSubmenu(file, title: "File", to: main)

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: #selector(EditorWindowController.editorUndo(_:)), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: #selector(EditorWindowController.editorRedo(_:)), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Duplicate", action: #selector(EditorWindowController.duplicateElement(_:)), keyEquivalent: "d")
        edit.addItem(withTitle: "Delete", action: #selector(EditorWindowController.deleteElement(_:)), keyEquivalent: "")
        addSubmenu(edit, title: "Edit", to: main)

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Zoom In", action: #selector(EditorWindowController.zoomIn(_:)), keyEquivalent: "+")
        view.addItem(withTitle: "Zoom Out", action: #selector(EditorWindowController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(withTitle: "Actual Size", action: #selector(EditorWindowController.actualSize(_:)), keyEquivalent: "0")
        view.addItem(withTitle: "Zoom to Fit", action: #selector(EditorWindowController.zoomToFitAction(_:)), keyEquivalent: "9")
        addSubmenu(view, title: "View", to: main)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        addSubmenu(window, title: "Window", to: main)
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }

    private func addSubmenu(_ submenu: NSMenu, title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        main.addItem(item)
    }
}
