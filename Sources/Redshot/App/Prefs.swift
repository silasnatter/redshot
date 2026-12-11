import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

/// What happens with a fresh capture (Greenshot calls these "destinations").
enum Destination: String, CaseIterable, Identifiable {
    case picker, editor, save, clipboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .picker: return "Ask every time (destination menu)"
        case .editor: return "Open in Redshot editor"
        case .save: return "Save directly to output folder"
        case .clipboard: return "Copy to clipboard"
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case png, jpg, heic, tiff

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var isLossy: Bool { self == .jpg || self == .heic }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        }
    }

    init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpg
        case "heic": self = .heic
        case "tif", "tiff": self = .tiff
        default: return nil
        }
    }
}

enum FullScreenMode: String, CaseIterable, Identifiable {
    case mouseScreen, allScreens
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mouseScreen: return "Screen under the mouse pointer"
        case .allScreens: return "All screens combined"
        }
    }
}

enum HotKeyAction: String, CaseIterable, Identifiable, Codable {
    case region, lastRegion, window, fullScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .region: return "Capture Region"
        case .lastRegion: return "Capture Last Region"
        case .window: return "Capture Active Window"
        case .fullScreen: return "Capture Full Screen"
        }
    }

    var defaultHotKey: HotKey {
        let mods: NSEvent.ModifierFlags = [.control, .shift]
        switch self {
        case .region: return HotKey(keyCode: UInt32(kVK_ANSI_4), modifiers: mods.rawValue)
        case .fullScreen: return HotKey(keyCode: UInt32(kVK_ANSI_3), modifiers: mods.rawValue)
        case .window: return HotKey(keyCode: UInt32(kVK_ANSI_5), modifiers: mods.rawValue)
        case .lastRegion: return HotKey(keyCode: UInt32(kVK_ANSI_6), modifiers: mods.rawValue)
        }
    }
}

struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var display: String { flags.symbols + KeyNames.name(for: UInt16(keyCode)) }

    /// Character used for menu key equivalents, nil for special keys.
    var menuKeyEquivalent: String? {
        guard KeyNames.special[UInt16(keyCode)] == nil, let c = KeyNames.character(for: UInt16(keyCode)) else { return nil }
        return c.lowercased()
    }
}

extension NSEvent.ModifierFlags {
    var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

enum KeyNames {
    static let special: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    static func name(for keyCode: UInt16) -> String {
        if let s = special[keyCode] { return s }
        return character(for: keyCode) ?? "#\(keyCode)"
    }

    /// Translates a virtual key code using the current keyboard layout (no modifiers).
    static func character(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }
}

/// All user settings, persisted in UserDefaults.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var destinations: Set<Destination> {
        didSet { d.set(destinations.map(\.rawValue), forKey: "destinations") }
    }
    @Published var outputFolder: String { didSet { d.set(outputFolder, forKey: "outputFolder") } }
    @Published var filenamePattern: String { didSet { d.set(filenamePattern, forKey: "filenamePattern") } }
    @Published var format: ImageFormat { didSet { d.set(format.rawValue, forKey: "format") } }
    @Published var jpegQuality: Double { didSet { d.set(jpegQuality, forKey: "jpegQuality") } }
    @Published var copyPathAfterSave: Bool { didSet { d.set(copyPathAfterSave, forKey: "copyPathAfterSave") } }
    @Published var captureCursor: Bool { didSet { d.set(captureCursor, forKey: "captureCursor") } }
    @Published var windowShadow: Bool { didSet { d.set(windowShadow, forKey: "windowShadow") } }
    @Published var fullScreenMode: FullScreenMode { didSet { d.set(fullScreenMode.rawValue, forKey: "fullScreenMode") } }
    @Published var showMagnifier: Bool { didSet { d.set(showMagnifier, forKey: "showMagnifier") } }
    @Published var playSound: Bool { didSet { d.set(playSound, forKey: "playSound") } }
    @Published var showToast: Bool { didSet { d.set(showToast, forKey: "showToast") } }
    @Published var hotKeys: [HotKeyAction: HotKey] {
        didSet {
            let dict = Dictionary(uniqueKeysWithValues: hotKeys.map { ($0.key.rawValue, $0.value) })
            d.set(try? JSONEncoder().encode(dict), forKey: "hotKeys")
        }
    }

    var lastRegion: CGRect? {
        get { d.string(forKey: "lastRegion").map { NSRectFromString($0) } }
        set { d.set(newValue.map { NSStringFromRect($0) }, forKey: "lastRegion") }
    }

    /// Running number for the ${NUM} filename placeholder.
    func nextNumber() -> Int {
        let n = d.integer(forKey: "counter") + 1
        d.set(n, forKey: "counter")
        return n
    }

    static let defaultPattern = "Redshot ${YYYY}-${MM}-${DD} ${hh}.${mm}.${ss} ${title}"

    private init() {
        if let raw = d.stringArray(forKey: "destinations") {
            destinations = Set(raw.compactMap(Destination.init(rawValue:)))
        } else {
            destinations = [.picker]
        }
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
        outputFolder = d.string(forKey: "outputFolder") ?? pictures.appendingPathComponent("Redshot").path
        filenamePattern = d.string(forKey: "filenamePattern") ?? Prefs.defaultPattern
        format = ImageFormat(rawValue: d.string(forKey: "format") ?? "") ?? .png
        jpegQuality = d.object(forKey: "jpegQuality") as? Double ?? 0.85
        copyPathAfterSave = d.bool(forKey: "copyPathAfterSave")
        captureCursor = d.bool(forKey: "captureCursor")
        windowShadow = d.bool(forKey: "windowShadow")
        fullScreenMode = FullScreenMode(rawValue: d.string(forKey: "fullScreenMode") ?? "") ?? .mouseScreen
        showMagnifier = d.object(forKey: "showMagnifier") as? Bool ?? true
        playSound = d.object(forKey: "playSound") as? Bool ?? true
        showToast = d.object(forKey: "showToast") as? Bool ?? true

        var keys: [HotKeyAction: HotKey] = [:]
        if let data = d.data(forKey: "hotKeys"),
           let dict = try? JSONDecoder().decode([String: HotKey].self, from: data) {
            for (k, v) in dict { if let a = HotKeyAction(rawValue: k) { keys[a] = v } }
        } else {
            for a in HotKeyAction.allCases { keys[a] = a.defaultHotKey }
        }
        hotKeys = keys
    }
}
