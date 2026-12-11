import AppKit
import UniformTypeIdentifiers

/// Destinations: file, clipboard, printer, other apps.
@MainActor
enum Output {
    // MARK: Encoding

    static func encode(_ image: CGImage, scale: CGFloat, format: ImageFormat, quality: Double) -> Data? {
        var image = image
        if format == .jpg, let flat = flattened(image) { image = flat }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if format.isLossy { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// JPEG has no alpha: put the image on white.
    private static func flattened(_ image: CGImage) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    // MARK: Filenames

    /// Expands Greenshot-style placeholders: ${YYYY} ${MM} ${DD} ${hh} ${mm} ${ss} ${title} ${user} ${hostname} ${NUM}
    static func filename(pattern: String, title: String, date: Date, consumeNumber: Bool = true) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        var s = pattern
        let replacements: [(String, () -> String)] = [
            ("${YYYY}", { String(c.year ?? 0) }),
            ("${MM}", { two(c.month) }),
            ("${DD}", { two(c.day) }),
            ("${hh}", { two(c.hour) }),
            ("${mm}", { two(c.minute) }),
            ("${ss}", { two(c.second) }),
            ("${title}", { sanitize(title) }),
            ("${user}", { NSUserName() }),
            ("${hostname}", { Host.current().localizedName ?? "Mac" }),
            ("${NUM}", { String(format: "%06d", consumeNumber ? Prefs.shared.nextNumber() : 1) }),
        ]
        for (key, value) in replacements where s.contains(key) {
            s = s.replacingOccurrences(of: key, with: value())
        }
        s = sanitize(s).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Redshot" : s
    }

    private static func sanitize(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\\n\r\t")
        let cleaned = s.components(separatedBy: bad).joined(separator: "-")
        return String(cleaned.prefix(120))
    }

    private static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let candidate = dir.appendingPathComponent("\(base) (\(i))").appendingPathExtension(ext)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }

    // MARK: Destinations

    static func write(_ capture: Capture, to url: URL) throws {
        let prefs = Prefs.shared
        let format = ImageFormat(fileExtension: url.pathExtension) ?? prefs.format
        guard let data = encode(capture.image, scale: capture.scale, format: format, quality: prefs.jpegQuality) else {
            throw NSError(domain: "Redshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "The image could not be encoded."])
        }
        try data.write(to: url, options: .atomic)
    }

    /// Saves into the configured output folder using the filename pattern.
    @discardableResult
    static func saveToOutputFolder(_ capture: Capture) throws -> URL {
        let prefs = Prefs.shared
        let folder = URL(fileURLWithPath: (prefs.outputFolder as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = filename(pattern: prefs.filenamePattern, title: capture.title, date: capture.date)
        let url = uniqueURL(folder.appendingPathComponent(name).appendingPathExtension(prefs.format.rawValue))
        try write(capture, to: url)
        if prefs.copyPathAfterSave && !prefs.destinations.contains(.clipboard) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
        return url
    }

    /// Shows a save panel. Calls back with the URL written, or nil.
    static func saveAs(_ capture: Capture, window: NSWindow?, completion: @escaping (URL?) -> Void) {
        let prefs = Prefs.shared
        let panel = NSSavePanel()
        panel.allowedContentTypes = [prefs.format.utType] + ImageFormat.allCases.filter { $0 != prefs.format }.map(\.utType)
        panel.allowsOtherFileTypes = false
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: (prefs.outputFolder as NSString).expandingTildeInPath)
        panel.nameFieldStringValue = filename(pattern: prefs.filenamePattern, title: capture.title, date: capture.date,
                                              consumeNumber: false) + "." + prefs.format.rawValue
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { completion(nil); return }
            do {
                try write(capture, to: url)
                completion(url)
            } catch {
                showError(error)
                completion(nil)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }

    static func copyToClipboard(_ capture: Capture) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = encode(capture.image, scale: capture.scale, format: .png, quality: 1) {
            pb.setData(png, forType: .png)
        }
        if let tiff = capture.nsImage.tiffRepresentation {
            pb.setData(tiff, forType: .tiff)
        }
    }

    /// Writes a temporary PNG and opens it with the default app (usually Preview).
    static func openExternally(_ capture: Capture) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Redshot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = filename(pattern: Prefs.defaultPattern, title: capture.title, date: capture.date, consumeNumber: false)
        let url = uniqueURL(dir.appendingPathComponent(name).appendingPathExtension("png"))
        do {
            try write(capture, to: url)
            NSWorkspace.shared.open(url)
        } catch {
            showError(error)
        }
    }

    static func print(_ capture: Capture, window: NSWindow?) {
        let image = capture.nsImage
        let view = NSImageView(frame: NSRect(origin: .zero, size: image.size))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        info.orientation = image.size.width > image.size.height ? .landscape : .portrait
        let op = NSPrintOperation(view: view, printInfo: info)
        op.jobTitle = capture.title
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    static func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(error: error)
        alert.runModal()
    }
}

@MainActor
enum CaptureSound {
    private static let sound: NSSound? = {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        return NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: "Tink")
    }()

    static func play() {
        guard Prefs.shared.playSound else { return }
        sound?.stop()
        sound?.play()
    }
}
