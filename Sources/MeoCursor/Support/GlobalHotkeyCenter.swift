import AppKit
import Carbon

/// Registers a system-wide Carbon hotkey and invokes a callback on press.
final class GlobalHotkeyCenter {
    static let shared = GlobalHotkeyCenter()

    /// Fired on the main queue when the registered hotkey is pressed.
    var onPressed: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let hotKeyID = EventHotKeyID(signature: OSType(0x4D454F48), id: 1) // 'MEOH'

    private init() {}

    deinit {
        unregister()
        removeHandler()
    }

    func register(_ chord: KeyChord) {
        unregister()
        guard chord.isUsableGlobalHotkey else { return }
        installHandlerIfNeeded()

        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(chord.keyCode),
            chord.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
            NSLog("[MeoCursor] hotkey registered %@", chord.displayString)
        } else {
            hotKeyRef = nil
            NSLog("[MeoCursor] hotkey register failed status=%d chord=%@", status, chord.displayString)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, _) -> OSStatus in
                guard let event else { return noErr }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr, hkID.signature == OSType(0x4D454F48) else {
                    return noErr
                }
                DispatchQueue.main.async {
                    GlobalHotkeyCenter.shared.onPressed?()
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &handlerRef
        )
        if status != noErr {
            handlerRef = nil
            NSLog("[MeoCursor] hotkey handler install failed status=%d", status)
        }
    }

    private func removeHandler() {
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }
}
