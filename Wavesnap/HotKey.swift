import AppKit
import Carbon.HIToolbox

/// The keys of a shortcut: one key and the modifiers held with it.
struct HotKey: Equatable {
    var keyCode: UInt32
    /// Carbon's modifier bits: `cmdKey`, `shiftKey`, `optionKey`, `controlKey`.
    var modifiers: UInt32

    /// ⇧⌘S, the capture shortcut Wavesnap starts with, wherever this keyboard has its S.
    static let standard = HotKey(keyCode: UInt32(keys.first { $0.value.cap == "S" }?.key ?? kVK_ANSI_S),
                                 modifiers: UInt32(cmdKey | shiftKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.allModifiers
    }

    /// The keys held in a key press, as the Mac reports them.
    init(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        var modifiers = 0
        if flags.contains(.command) { modifiers |= cmdKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.control) { modifiers |= controlKey }
        self.init(keyCode: UInt32(keyCode), modifiers: UInt32(modifiers))
    }

    private static let allModifiers = UInt32(cmdKey | shiftKey | optionKey | controlKey)

    private func holds(_ modifier: Int) -> Bool { modifiers & UInt32(modifier) != 0 }

    /// The shortcut as it is written on screen, one character a key: "⇧⌘S". Modifiers come in the
    /// Mac's own order. Empty for a key that has no single character to stand for it.
    var label: String {
        guard let key = Self.keys[Int(keyCode)] else { return "" }
        var label = ""
        if holds(controlKey) { label += "⌃" }
        if holds(optionKey) { label += "⌥" }
        if holds(shiftKey) { label += "⇧" }
        if holds(cmdKey) { label += "⌘" }
        return label + key.cap
    }

    /// Why these keys can't be the capture shortcut, in words for the Settings screen; nil when they can.
    var problem: String? {
        guard Self.keys[Int(keyCode)] != nil else {
            return "That key can't be used. Try a letter, a number or an arrow key."
        }
        guard holds(cmdKey) || holds(controlKey) || holds(optionKey) else {
            return "Hold ⌘, ⌃ or ⌥ as well, so it doesn't go off while you type."
        }
        // ⌘ with one key belongs to the app in front: ⌘C, ⌘V, ⌘Q…
        if holds(cmdKey), !holds(shiftKey), !holds(optionKey), !holds(controlKey) {
            return "⌘ with one key is used by other apps. Hold ⇧, ⌥ or ⌃ too."
        }
        return nil
    }

    /// The key and modifiers as a menu shows them beside an item.
    var keyEquivalent: String { Self.keys[Int(keyCode)]?.menu ?? "" }

    var keyEquivalentModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if holds(cmdKey) { flags.insert(.command) }
        if holds(shiftKey) { flags.insert(.shift) }
        if holds(optionKey) { flags.insert(.option) }
        if holds(controlKey) { flags.insert(.control) }
        return flags
    }

    /// What a key types on the keyboard in use: the one marked Q in Britain types A in France. Nil
    /// for a keyboard without Latin letters, where shortcuts go by the usual ones.
    private static func typed(_ code: Int) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layout = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, count = 0
        var letters = [UniChar](repeating: 0, count: 4)
        let status = layout.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, letters.count, &count, &letters)
        }
        guard status == noErr, count == 1, let letter = UnicodeScalar(letters[0]), (0x21...0x7E).contains(letter.value) else { return nil }
        return String(letter).uppercased()
    }

    /// The keys a shortcut can end in: what is printed on the key, and what a menu calls it.
    private static let keys: [Int: (cap: String, menu: String)] = {
        var keys: [Int: (cap: String, menu: String)] = [:]
        let printed: [(Int, String)] = [
            (kVK_ANSI_A, "A"), (kVK_ANSI_B, "B"), (kVK_ANSI_C, "C"), (kVK_ANSI_D, "D"), (kVK_ANSI_E, "E"),
            (kVK_ANSI_F, "F"), (kVK_ANSI_G, "G"), (kVK_ANSI_H, "H"), (kVK_ANSI_I, "I"), (kVK_ANSI_J, "J"),
            (kVK_ANSI_K, "K"), (kVK_ANSI_L, "L"), (kVK_ANSI_M, "M"), (kVK_ANSI_N, "N"), (kVK_ANSI_O, "O"),
            (kVK_ANSI_P, "P"), (kVK_ANSI_Q, "Q"), (kVK_ANSI_R, "R"), (kVK_ANSI_S, "S"), (kVK_ANSI_T, "T"),
            (kVK_ANSI_U, "U"), (kVK_ANSI_V, "V"), (kVK_ANSI_W, "W"), (kVK_ANSI_X, "X"), (kVK_ANSI_Y, "Y"),
            (kVK_ANSI_Z, "Z"),
            (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"), (kVK_ANSI_4, "4"),
            (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"), (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"),
            (kVK_ANSI_Minus, "-"), (kVK_ANSI_Equal, "="), (kVK_ANSI_LeftBracket, "["),
            (kVK_ANSI_RightBracket, "]"), (kVK_ANSI_Backslash, "\\"), (kVK_ANSI_Semicolon, ";"),
            (kVK_ANSI_Quote, "'"), (kVK_ANSI_Comma, ","), (kVK_ANSI_Period, "."), (kVK_ANSI_Slash, "/"),
            (kVK_ANSI_Grave, "`"),
        ]
        for (code, usual) in printed {
            // Digits stay digits, also where they are typed with Shift.
            let cap = Int(usual) == nil ? typed(code) ?? usual : usual
            keys[code] = (cap, cap.lowercased())
        }
        func arrow(_ key: Int) -> String { String(UnicodeScalar(UInt16(key)).map(Character.init) ?? " ") }
        keys[kVK_Space] = ("␣", " ")
        keys[kVK_Return] = ("↩", "\r")
        keys[kVK_Tab] = ("⇥", "\t")
        keys[kVK_LeftArrow] = ("←", arrow(NSLeftArrowFunctionKey))
        keys[kVK_RightArrow] = ("→", arrow(NSRightArrowFunctionKey))
        keys[kVK_UpArrow] = ("↑", arrow(NSUpArrowFunctionKey))
        keys[kVK_DownArrow] = ("↓", arrow(NSDownArrowFunctionKey))
        return keys
    }()
}
