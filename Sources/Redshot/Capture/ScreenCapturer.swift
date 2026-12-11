import AppKit
import ScreenCaptureKit

/// A finished capture, ready for a destination.
struct Capture {
    var image: CGImage
    var scale: CGFloat
    var title: String
    var date = Date()

    var pointSize: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    var nsImage: NSImage { NSImage(cgImage: image, size: pointSize) }
}

/// Frozen picture of one display.
struct ScreenShot {
    let screen: NSScreen
    /// Cocoa global coordinates (origin bottom-left of the primary screen).
    let frame: CGRect
    let scale: CGFloat
    let image: CGImage
}

struct WindowInfo {
    let id: CGWindowID
    /// Cocoa global coordinates.
    let frame: CGRect
    let title: String
    let app: String
    let pid: pid_t

    var displayTitle: String { title.isEmpty ? app : title }
}

enum CaptureError: LocalizedError {
    case noDisplay, windowNotFound
    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No display could be captured."
        case .windowNotFound: return "The window could not be found."
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

enum Geometry {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Quartz (top-left origin) → Cocoa (bottom-left origin) global rect.
    static func cocoaRect(fromQuartz r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func quartzPoint(fromCocoa p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }
}

@MainActor
enum ScreenCapturer {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Captures the given screens (default: all) as frozen images.
    static func captureScreens(_ screens: [NSScreen]? = nil) async throws -> [ScreenShot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let myPID = ProcessInfo.processInfo.processIdentifier
        let mine = content.applications.filter { $0.processID == myPID }
        var shots: [ScreenShot] = []
        for screen in screens ?? NSScreen.screens {
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let scale = screen.backingScaleFactor
            let config = SCStreamConfiguration()
            config.width = Int((screen.frame.width * scale).rounded())
            config.height = Int((screen.frame.height * scale).rounded())
            config.showsCursor = Prefs.shared.captureCursor
            config.captureResolution = .best
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            shots.append(ScreenShot(screen: screen, frame: screen.frame, scale: scale, image: image))
        }
        if shots.isEmpty { throw CaptureError.noDisplay }
        return shots
    }

    /// Captures a single window independent of what overlaps it.
    static func captureWindow(id: CGWindowID) async throws -> (CGImage, CGFloat) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = !Prefs.shared.windowShadow
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, scale)
    }

    /// Normal application windows, front to back.
    static func windowList() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        let myPID = ProcessInfo.processInfo.processIdentifier
        return list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != myPID,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width > 30, bounds.height > 30,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01
            else { return nil }
            return WindowInfo(id: number,
                              frame: Geometry.cocoaRect(fromQuartz: bounds),
                              title: info[kCGWindowName as String] as? String ?? "",
                              app: info[kCGWindowOwnerName as String] as? String ?? "",
                              pid: pid)
        }
    }

    /// Cuts a global (Cocoa) rect out of the frozen screens; works across multiple displays.
    static func compose(rect: CGRect, from shots: [ScreenShot], title: String) -> Capture? {
        let parts = shots.filter { $0.frame.intersects(rect) }
        guard !parts.isEmpty, rect.width >= 1, rect.height >= 1 else { return nil }

        if parts.count == 1, let shot = parts.first {
            let r = rect.intersection(shot.frame)
            guard let cropped = shot.image.cropping(to: pixelRect(of: r, in: shot)) else { return nil }
            return Capture(image: cropped, scale: shot.scale, title: title)
        }

        let scale = parts.map(\.scale).max() ?? 1
        let width = Int((rect.width * scale).rounded()), height = Int((rect.height * scale).rounded())
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        for shot in parts {
            let r = rect.intersection(shot.frame)
            guard let cropped = shot.image.cropping(to: pixelRect(of: r, in: shot)) else { continue }
            // Cocoa and CGContext both have a bottom-left origin.
            let dest = CGRect(x: (r.minX - rect.minX) * scale, y: (r.minY - rect.minY) * scale,
                              width: r.width * scale, height: r.height * scale)
            ctx.draw(cropped, in: dest)
        }
        guard let image = ctx.makeImage() else { return nil }
        return Capture(image: image, scale: scale, title: title)
    }

    /// Pixel rect (top-left origin) of a global rect inside one screenshot.
    static func pixelRect(of r: CGRect, in shot: ScreenShot) -> CGRect {
        let s = shot.scale
        return CGRect(x: (r.minX - shot.frame.minX) * s,
                      y: (shot.frame.maxY - r.maxY) * s,
                      width: r.width * s,
                      height: r.height * s).integral
    }
}
