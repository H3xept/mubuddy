/// A key combo of `key COMBO`, parsed as `keys_parse_combo()` in `firmware/src/keys.c`: modifiers and one key of
/// the HID keyboard page.
public struct KeyCombo: Equatable, Sendable {
    public struct Modifiers: OptionSet, Equatable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        // The bits of the HID modifier byte.
        public static let ctrl = Modifiers(rawValue: 0x01)
        public static let shift = Modifiers(rawValue: 0x02)
        public static let alt = Modifiers(rawValue: 0x04)
        public static let cmd = Modifiers(rawValue: 0x08)
    }

    public var modifiers: Modifiers
    /// The HID keyboard usage (page 0x07).
    public var usage: UInt8

    public init(modifiers: Modifiers, usage: UInt8) {
        self.modifiers = modifiers
        self.usage = usage
    }

    static let modifierNames: [String: Modifiers] = [
        "cmd": .cmd, "gui": .cmd, "ctrl": .ctrl, "alt": .alt, "opt": .alt, "shift": .shift,
    ]

    static let namedKeys: [String: UInt8] = [
        "return": 0x28, "enter": 0x28, "escape": 0x29, "esc": 0x29,
        "backspace": 0x2A, "delete": 0x2A, "tab": 0x2B, "space": 0x2C,
        "right": 0x4F, "left": 0x50, "down": 0x51, "up": 0x52,
        "home": 0x4A, "end": 0x4D, "pageup": 0x4B, "pagedown": 0x4E,
        "forwarddelete": 0x4C,
    ]

    /// Nil for a combo the firmware rejects (`bad argument`). The firmware's media keys (`volup`, `eject`, ...) are
    /// nil too: they are consumer usages, and AXe sends only keyboard usages.
    init?(_ combo: Substring) {
        var modifiers = Modifiers()
        var rest = combo
        while true {
            guard !rest.isEmpty else { return nil }
            // A "+" that starts a word is the plus key, e.g. "cmd++".
            let plus = rest.dropFirst().firstIndex(of: "+")
            let word = rest[..<(plus ?? rest.endIndex)].lowercased()
            if let modifier = Self.modifierNames[word] {
                modifiers.insert(modifier)
            } else if plus != nil {
                return nil
            } else if let usage = Self.namedKeys[word] {
                self.init(modifiers: modifiers, usage: usage)
                return
            } else if word.utf8.count == 1, let key = asciiKey(word.utf8.first!) {
                // "cmd+A" is the a key: shift comes only from an explicit modifier, or from a shifted character.
                self.init(modifiers: key.shift ? modifiers.union(.shift) : modifiers, usage: key.usage)
                return
            } else {
                return nil
            }
            // Modifiers alone are not a combo.
            guard let plus else { return nil }
            rest = rest[rest.index(after: plus)...]
        }
    }

    /// AXe's codes of the left-hand modifier keys, in the order they go down.
    var axeModifiers: [Int] {
        [(Modifiers.ctrl, 224), (.shift, 225), (.alt, 226), (.cmd, 227)].filter { modifiers.contains($0.0) }.map(\.1)
    }
}

/// The US-layout key of an ASCII character, as `keys_from_ascii()` in `firmware/src/keys.c`. Nil: no key.
func asciiKey(_ c: UInt8) -> (shift: Bool, usage: UInt8)? {
    switch c {
    case UInt8(ascii: "a")...UInt8(ascii: "z"): return (false, 0x04 + c - UInt8(ascii: "a"))
    case UInt8(ascii: "A")...UInt8(ascii: "Z"): return (true, 0x04 + c - UInt8(ascii: "A"))
    case UInt8(ascii: "1")...UInt8(ascii: "9"): return (false, 0x1E + c - UInt8(ascii: "1"))
    case UInt8(ascii: "0"): return (false, 0x27)
    case UInt8(ascii: " "): return (false, 0x2C)
    case UInt8(ascii: "\n"): return (false, 0x28)
    case UInt8(ascii: "\t"): return (false, 0x2B)
    default: break
    }
    if let i = unshiftedPunctuation.firstIndex(of: c) { return (false, punctuationUsage[i]) }
    if let i = shiftedPunctuation.firstIndex(of: c) { return (true, punctuationUsage[i]) }
    if let i = shiftedDigits.firstIndex(of: c) { return (true, i == 0 ? 0x27 : 0x1E + UInt8(i - 1)) }
    return nil
}

private let unshiftedPunctuation = Array("-=[]\\;'`,./".utf8)
private let shiftedPunctuation = Array("_+{}|:\"~<>?".utf8)
private let punctuationUsage: [UInt8] = [0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38]
private let shiftedDigits = Array(")!@#$%^&*(".utf8)
