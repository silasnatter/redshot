import AppKit
import Carbon

/// Global hotkeys via Carbon's RegisterEventHotKey (needs no Accessibility permission).
@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    var handler: ((HotKeyAction) -> Void)?
    private(set) var failed: [HotKeyAction] = []

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: HotKeyAction] = [:]
    private var handlerInstalled = false

    func registerAll() {
        unregisterAll()
        installHandlerIfNeeded()
        failed = []
        var nextID: UInt32 = 1
        for action in HotKeyAction.allCases {
            guard let hk = Prefs.shared.hotKeys[action] else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: OSType(0x5244_5348), id: nextID) // 'RDSH'
            let status = RegisterEventHotKey(hk.keyCode, Self.carbonModifiers(hk.flags), hkID,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[nextID] = action
            } else {
                failed.append(action)
            }
            nextID += 1
        }
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }

    fileprivate func fire(_ id: UInt32) {
        if let action = actions[id] { handler?(action) }
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hkID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            guard status == noErr else { return status }
            let id = hkID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotKeyManager.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }
}
