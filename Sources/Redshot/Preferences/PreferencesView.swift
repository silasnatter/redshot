import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class PreferencesWindowController: NSWindowController {
    static let shared = PreferencesWindowController()

    private init() {
        let hosting = NSHostingController(rootView: PreferencesView())
        let window = NSWindow(contentViewController: hosting)
        window.title = "Redshot Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PreferencesView: View {
    var body: some View {
        TabView {
            OutputTab().tabItem { Label("Output", systemImage: "square.and.arrow.down") }
            CaptureTab().tabItem { Label("Capture", systemImage: "camera.viewfinder") }
            HotKeysTab().tabItem { Label("Hotkeys", systemImage: "keyboard") }
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 560, height: 470)
    }
}

private struct OutputTab: View {
    @ObservedObject var prefs = Prefs.shared

    private func destinationBinding(_ d: Destination) -> Binding<Bool> {
        Binding(get: { prefs.destinations.contains(d) }, set: { on in
            if on { prefs.destinations.insert(d) } else { prefs.destinations.remove(d) }
        })
    }

    var body: some View {
        Form {
            Section("After capture") {
                Toggle(Destination.picker.title, isOn: destinationBinding(.picker))
                ForEach([Destination.editor, .save, .clipboard]) { d in
                    Toggle(d.title, isOn: destinationBinding(d))
                        .disabled(prefs.destinations.contains(.picker))
                }
            }
            Section("Files") {
                LabeledContent("Output folder") {
                    HStack {
                        Text((prefs.outputFolder as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                TextField("Filename pattern", text: $prefs.filenamePattern)
                Text("Placeholders: ${YYYY} ${MM} ${DD} ${hh} ${mm} ${ss} ${title} ${user} ${hostname} ${NUM}\nExample: "
                     + Output.filename(pattern: prefs.filenamePattern, title: "Safari", date: Date(), consumeNumber: false)
                     + "." + prefs.format.rawValue)
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Format", selection: $prefs.format) {
                    ForEach(ImageFormat.allCases) { Text($0.title).tag($0) }
                }
                if prefs.format.isLossy {
                    LabeledContent("Quality") {
                        Slider(value: $prefs.jpegQuality, in: 0.3...1) { Text("Quality") } minimumValueLabel: { Text("Low") } maximumValueLabel: { Text("High") }
                            .labelsHidden()
                    }
                }
                Toggle("Copy file path to clipboard after saving", isOn: $prefs.copyPathAfterSave)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: (prefs.outputFolder as NSString).expandingTildeInPath)
        if panel.runModal() == .OK, let url = panel.url { prefs.outputFolder = url.path }
    }
}

private struct CaptureTab: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Form {
            Section("Capture") {
                Toggle("Include mouse pointer", isOn: $prefs.captureCursor)
                Toggle("Include window shadow (active window capture)", isOn: $prefs.windowShadow)
                Picker("Full screen captures", selection: $prefs.fullScreenMode) {
                    ForEach(FullScreenMode.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Region selection") {
                Toggle("Show magnifier", isOn: $prefs.showMagnifier)
                Text("While selecting: Space toggles window detection, Z toggles the magnifier, arrow keys move the pointer by one pixel (⇧ = 10), Esc or right-click cancels.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Feedback") {
                Toggle("Play camera sound", isOn: $prefs.playSound)
                Toggle("Show notifications", isOn: $prefs.showToast)
            }
        }
        .formStyle(.grouped)
    }
}

private struct HotKeysTab: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Form {
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        HotKeyRecorder(hotKey: Binding(
                            get: { prefs.hotKeys[action] },
                            set: { prefs.hotKeys[action] = $0; hotKeysChanged() }))
                            .frame(width: 150, height: 24)
                    }
                }
            } footer: {
                Text("Click a field and press the new shortcut. ⌫ removes it, Esc cancels.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !HotKeyManager.shared.failed.isEmpty {
                Text("Already used by another app: " + HotKeyManager.shared.failed.map(\.title).joined(separator: ", "))
                    .foregroundStyle(.red)
            }
            Button("Restore Defaults") {
                for a in HotKeyAction.allCases { prefs.hotKeys[a] = a.defaultHotKey }
                hotKeysChanged()
            }
        }
        .formStyle(.grouped)
    }

    private func hotKeysChanged() {
        HotKeyManager.shared.registerAll()
        (NSApp.delegate as? AppDelegate)?.rebuildMenu()
    }
}

private struct GeneralTab: View {
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Toggle("Launch Redshot at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            Output.showError(error)
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
            Section("Permissions") {
                LabeledContent("Screen Recording") {
                    HStack {
                        Text(ScreenCapturer.hasPermission ? "Granted" : "Not granted")
                            .foregroundStyle(ScreenCapturer.hasPermission ? .green : .red)
                        Button("Open System Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            Section("About") {
                Text("Redshot – a screenshot tool for macOS, inspired by Greenshot for Windows.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Hotkey recorder

struct HotKeyRecorder: NSViewRepresentable {
    @Binding var hotKey: HotKey?

    func makeNSView(context: Context) -> RecorderButton {
        let b = RecorderButton()
        b.onChange = { hotKey = $0 }
        b.hotKey = hotKey
        return b
    }

    func updateNSView(_ nsView: RecorderButton, context: Context) {
        nsView.onChange = { hotKey = $0 }
        if !nsView.isRecording { nsView.hotKey = hotKey }
    }
}

final class RecorderButton: NSButton {
    var onChange: ((HotKey?) -> Void)?
    var hotKey: HotKey? { didSet { updateTitle() } }
    private(set) var isRecording = false

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(startRecording)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    private func updateTitle() {
        title = isRecording ? "Type shortcut…" : (hotKey?.display ?? "None")
    }

    @objc private func startRecording() {
        isRecording = true
        HotKeyManager.shared.unregisterAll()
        updateTitle()
        window?.makeFirstResponder(self)
    }

    private func stopRecording() {
        isRecording = false
        updateTitle()
        HotKeyManager.shared.registerAll()
    }

    override func resignFirstResponder() -> Bool {
        if isRecording { stopRecording() }
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }
        record(event)
    }

    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 53: // Esc
            stopRecording()
        case 51, 117: // Delete
            hotKey = nil
            onChange?(nil)
            stopRecording()
        default:
            let isFunctionKey = (KeyNames.special[event.keyCode] ?? "").hasPrefix("F")
            guard !flags.isEmpty || isFunctionKey else { NSSound.beep(); return }
            let hk = HotKey(keyCode: UInt32(event.keyCode), modifiers: flags.rawValue)
            hotKey = hk
            isRecording = false
            onChange?(hk)
            updateTitle()
        }
    }
}
