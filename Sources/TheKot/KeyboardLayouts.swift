import Carbon
import Foundation

/// A physical key press, independent of the layout it was typed in.
struct KeyStroke {
    let keyCode: UInt16
    let shift: Bool
    let capsLock: Bool
}

/// A keyboard layout input source plus the data needed to translate key codes into characters.
final class KeyboardLayout {
    let source: TISInputSource
    let id: String
    let language: String
    let name: String
    private let layoutData: Data

    init?(source: TISInputSource) {
        self.source = source
        guard
            let id: String = Self.property(source, kTISPropertyInputSourceID),
            let languages: [String] = Self.property(source, kTISPropertyInputSourceLanguages),
            let language = languages.first,
            let data: Data = Self.property(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        self.id = id
        self.language = String(language.prefix(2))
        self.name = Self.property(source, kTISPropertyLocalizedName) ?? id
        self.layoutData = data
    }

    /// Character produced by a physical key in this layout, independent of the active layout.
    func character(for stroke: KeyStroke) -> String? {
        var modifiers: UInt32 = 0
        if stroke.shift { modifiers |= UInt32(shiftKey >> 8) }
        if stroke.capsLock { modifiers |= UInt32(alphaLock >> 8) }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layoutData.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(
                base.assumingMemoryBound(to: UCKeyboardLayout.self),
                stroke.keyCode,
                UInt16(kUCKeyActionDown),
                modifiers,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }

    func text(for strokes: [KeyStroke]) -> String {
        strokes.map { character(for: $0) ?? "" }.joined()
    }

    /// Character → key that produces it in this layout (unshifted keys win over shifted ones).
    lazy var strokesByCharacter: [Character: KeyStroke] = {
        var map: [Character: KeyStroke] = [:]
        for shift in [false, true] {
            for keyCode in UInt16(0)...50 where ![36, 48, 49].contains(keyCode) {
                let stroke = KeyStroke(keyCode: keyCode, shift: shift, capsLock: false)
                guard let character = character(for: stroke), character.count == 1, let first = character.first,
                      !first.isWhitespace, map[first] == nil else { continue }
                map[first] = stroke
            }
        }
        return map
    }()

    /// Retypes arbitrary text typed in this layout as if it had been typed in `other`. Unknown characters are kept.
    /// Punctuation follows the key that was pressed ("ghbdtn? rfr ltkf&" → "привет, как дела?"), except when the key
    /// is a letter in `other`: then it becomes that letter only inside a word ("rjvgm.nth" → "компьютер"),
    /// while at the end of a word it stays punctuation ("ghbdtn," → "привет,", not "приветб").
    func convert(_ text: String, to other: KeyboardLayout) -> String {
        let characters = Array(text)
        return String(characters.indices.map { index in
            let character = characters[index]
            guard let stroke = strokesByCharacter[character], let converted = other.character(for: stroke),
                  converted.count == 1, let result = converted.first else { return character }
            if !character.isLetter && !character.isNumber && result.isLetter {
                let nextIsLetter = index + 1 < characters.count && characters[index + 1].isLetter
                if !nextIsLetter { return character }
            }
            return result
        })
    }

    func select() {
        TISSelectInputSource(source)
    }

    private static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        let value = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
        return value as? T
    }
}

/// Keeps track of the enabled Russian and English layouts.
final class KeyboardLayouts {
    private var layouts: [KeyboardLayout] = []
    /// Last layout seen active for each language, so we switch back to the user's preferred one.
    private var preferred: [String: String] = [:]

    init() {
        reload()
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in self?.reload() }
    }

    func reload() {
        let filter: [String: Any] = [
            kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ]
        let list = TISCreateInputSourceList(filter as CFDictionary, false)?
            .takeRetainedValue() as? [TISInputSource] ?? []
        layouts = list.compactMap(KeyboardLayout.init)
    }

    var current: KeyboardLayout? {
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let id = KeyboardLayout(source: source)?.id else { return nil }
        if layouts.first(where: { $0.id == id }) == nil { reload() }
        guard let layout = layouts.first(where: { $0.id == id }) else { return nil }
        preferred[layout.language] = layout.id
        return layout
    }

    /// The layout of the "other" language for a RU/EN pair.
    func counterpart(of layout: KeyboardLayout) -> KeyboardLayout? {
        let target: String
        switch layout.language {
        case "ru": target = "en"
        case "en": target = "ru"
        default: return nil
        }
        let candidates = layouts.filter { $0.language == target }
        if let id = preferred[target], let match = candidates.first(where: { $0.id == id }) {
            return match
        }
        return candidates.first
    }

    func layout(id: String) -> KeyboardLayout? {
        layouts.first { $0.id == id }
    }

    func layout(language: String) -> KeyboardLayout? {
        let candidates = layouts.filter { $0.language == language }
        if let id = preferred[language], let match = candidates.first(where: { $0.id == id }) {
            return match
        }
        return candidates.first
    }

    /// Converts selected text between RU and EN. The source language is the one most letters belong to.
    func convertText(_ text: String) -> (text: String, target: KeyboardLayout)? {
        var cyrillic = 0
        var latin = 0
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            if (0x0400...0x04FF).contains(scalar.value) { cyrillic += 1 } else if scalar.isASCII { latin += 1 }
        }
        guard cyrillic + latin > 0 else { return nil }
        let (from, to) = cyrillic > latin ? ("ru", "en") : ("en", "ru")
        guard let source = layout(language: from), let target = layout(language: to) else { return nil }
        return (source.convert(text, to: target), target)
    }
}
