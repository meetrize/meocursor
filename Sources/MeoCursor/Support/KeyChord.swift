import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut: key code + modifier flags (command / option / control / shift).
struct KeyChord: Equatable {
    var keyCode: UInt16
    /// Only `.command`, `.option`, `.control`, `.shift` are meaningful.
    var modifiers: NSEvent.ModifierFlags

    static let defaultToggleWindow = KeyChord(
        keyCode: UInt16(kVK_ANSI_1),
        modifiers: [.command, .option]
    )

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
    }

    init?(dictionary: [String: Any]) {
        guard let code = dictionary["keyCode"] as? Int,
              let raw = dictionary["modifiers"] as? UInt
        else { return nil }
        self.init(keyCode: UInt16(code), modifiers: NSEvent.ModifierFlags(rawValue: raw))
    }

    var dictionary: [String: Any] {
        [
            "keyCode": Int(keyCode),
            "modifiers": modifiers.rawValue,
        ]
    }

    /// Carbon `RegisterEventHotKey` modifier mask.
    var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.command) { mask |= UInt32(cmdKey) }
        if modifiers.contains(.option) { mask |= UInt32(optionKey) }
        if modifiers.contains(.control) { mask |= UInt32(controlKey) }
        if modifiers.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }

    /// Human-readable, e.g. `⌘⌥1`.
    var displayString: String {
        var parts = ""
        if modifiers.contains(.control) { parts += "⌃" }
        if modifiers.contains(.option) { parts += "⌥" }
        if modifiers.contains(.shift) { parts += "⇧" }
        if modifiers.contains(.command) { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode)
        return parts
    }

    /// Prefer at least one non-shift modifier so global chords stay intentional.
    var isUsableGlobalHotkey: Bool {
        let nonShift = modifiers.intersection([.command, .option, .control])
        return !nonShift.isEmpty
    }

    static func from(event: NSEvent) -> KeyChord? {
        // Ignore pure modifier presses.
        let code = event.keyCode
        if code == UInt16(kVK_Command) || code == UInt16(kVK_Shift)
            || code == UInt16(kVK_Option) || code == UInt16(kVK_Control)
            || code == UInt16(kVK_RightCommand) || code == UInt16(kVK_RightShift)
            || code == UInt16(kVK_RightOption) || code == UInt16(kVK_RightControl)
            || code == UInt16(kVK_Function)
        {
            return nil
        }
        let chord = KeyChord(keyCode: code, modifiers: event.modifierFlags)
        guard chord.isUsableGlobalHotkey else { return nil }
        return chord
    }

    private static func keyLabel(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Grave: return "`"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_Escape: return "⎋"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: return "Key\(keyCode)"
        }
    }
}
