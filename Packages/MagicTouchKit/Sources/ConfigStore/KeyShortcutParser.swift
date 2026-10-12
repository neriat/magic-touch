import ConfigModel
import Foundation

/// A parsed `"keys"` string such as `"cmd+shift+t"` (docs/06 §1.1).
public struct KeyShortcut: Sendable, Hashable {
    /// The virtual key code (ANSI layout).
    public var keyCode: UInt16
    /// The modifiers, in the order ⌃ ⌥ ⇧ ⌘ fn.
    public var modifiers: [Modifier]
    /// A display string such as "⇧⌘T".
    public var display: String

    /// Creates a shortcut.
    public init(keyCode: UInt16, modifiers: [Modifier], display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }
}

/// Parses the readable shortcut syntax: modifier names and one key, joined with `+`.
///
/// - Modifiers: `cmd`/`command`, `opt`/`alt`/`option`, `ctrl`/`control`, `shift`, `fn`.
/// - Keys: letters, digits, `f1`–`f20`, `left`/`right`/`up`/`down`, `space`, `tab`, `return`/`enter`,
///   `escape`/`esc`, `delete`/`backspace`, `forwarddelete`, `home`, `end`, `pageup`, `pagedown`,
///   punctuation by character (`-`, `=`, `[`, `]`, `\`, `;`, `'`, `,`, `.`, `/`, `` ` ``), and
///   `plus`/`minus` as names for `=` and `-` (so zoom is `cmd+plus`).
public enum KeyShortcutParser {
    /// Why a `"keys"` string could not be parsed.
    public struct ParseError: Error, Equatable, CustomStringConvertible {
        /// A message for `mtctl validate`.
        public let description: String
    }

    /// Parses `text`.
    public static func parse(_ text: String) throws(ParseError) -> KeyShortcut {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { throw ParseError(description: "empty shortcut") }
        var parts = trimmed.split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        // "cmd++" means Command and the + key; treat it as "plus".
        if parts.count >= 2 && parts.suffix(2).allSatisfy(\.isEmpty) {
            parts.removeLast(2)
            parts.append("plus")
        }
        guard let keyName = parts.popLast(), !keyName.isEmpty else {
            throw ParseError(description: "\"\(text)\" has no key after the modifiers")
        }
        var modifiers: Set<Modifier> = []
        for part in parts {
            guard let modifier = modifierNames[part] else {
                if keyCodes[part] != nil {
                    throw ParseError(description: "\"\(text)\" has more than one key; put the key last")
                }
                throw ParseError(
                    description: "unknown modifier \"\(part)\" in \"\(text)\" (use cmd, opt, ctrl, shift, fn)")
            }
            guard modifiers.insert(modifier).inserted else {
                throw ParseError(description: "modifier \"\(part)\" appears twice in \"\(text)\"")
            }
        }
        guard let keyCode = keyCodes[keyName] else {
            throw ParseError(description: "unknown key \"\(keyName)\" in \"\(text)\"")
        }
        let ordered = Modifier.displayOrder.filter { modifiers.contains($0) }
        let display = ordered.map(\.symbol).joined() + keyDisplay(keyName)
        return KeyShortcut(keyCode: keyCode, modifiers: ordered, display: display)
    }

    static let modifierNames: [String: Modifier] = [
        "cmd": .cmd, "command": .cmd, "⌘": .cmd,
        "opt": .opt, "option": .opt, "alt": .opt, "⌥": .opt,
        "ctrl": .ctrl, "control": .ctrl, "⌃": .ctrl,
        "shift": .shift, "⇧": .shift,
        "fn": .fn,
    ]

    /// ANSI virtual key codes (HIToolbox `kVK_*`).
    static let keyCodes: [String: UInt16] = {
        var codes: [String: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
            "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
            "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
            ".": 47, "`": 50,
            "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53,
            "esc": 53, "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126, "plus": 24, "minus": 27,
        ]
        let functionKeys: [UInt16] = [
            122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
        ]
        for (index, code) in functionKeys.enumerated() { codes["f\(index + 1)"] = code }
        return codes
    }()

    // swiftlint:disable cyclomatic_complexity
    static func keyDisplay(_ name: String) -> String {
        switch name {
        case "return", "enter": "↩"
        case "tab": "⇥"
        case "space": "Space"
        case "delete", "backspace": "⌫"
        case "forwarddelete": "⌦"
        case "escape", "esc": "⎋"
        case "home": "↖"
        case "end": "↘"
        case "pageup": "⇞"
        case "pagedown": "⇟"
        case "left": "←"
        case "right": "→"
        case "up": "↑"
        case "down": "↓"
        case "plus": "+"
        case "minus": "-"
        default: name.uppercased()
        }
    }
    // swiftlint:enable cyclomatic_complexity
}

extension KeyShortcutParser {
    /// The readable name of a key code, such as `"t"`, `"left"` or `"f5"`, or `nil` when the
    /// syntax has no name for it. Aliases (`enter`, `esc`, `plus`, …) are never returned.
    public static func keyName(for keyCode: UInt16) -> String? {
        canonicalNames[keyCode]
    }

    /// The `"keys"` string for a key code and modifiers, such as `"cmd+shift+t"`, or `nil` when
    /// the key has no name. Parsing it gives the same key code and modifiers back.
    public static func keysString(keyCode: UInt16, modifiers: [Modifier]) -> String? {
        guard let name = keyName(for: keyCode) else { return nil }
        let order: [Modifier] = [.cmd, .ctrl, .opt, .shift, .fn]
        let parts = order.filter { modifiers.contains($0) }.map(\.rawValue) + [name]
        return parts.joined(separator: "+")
    }

    private static let canonicalNames: [UInt16: String] = {
        let aliases: Set = ["enter", "backspace", "esc", "plus", "minus"]
        var names: [UInt16: String] = [:]
        for (name, code) in keyCodes where !aliases.contains(name) { names[code] = name }
        return names
    }()
}

extension Modifier {
    /// The order modifiers are shown in: ⌃ ⌥ ⇧ ⌘ fn.
    public static let displayOrder: [Modifier] = [.ctrl, .opt, .shift, .cmd, .fn]

    /// The modifier's symbol, such as "⌘".
    public var symbol: String {
        switch self {
        case .ctrl: "⌃"
        case .opt: "⌥"
        case .shift: "⇧"
        case .cmd: "⌘"
        case .fn: "fn "
        }
    }
}
