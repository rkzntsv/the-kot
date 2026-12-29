import AppKit
import Carbon

/// Listens to the keyboard via a CGEventTap, fixes words typed in the wrong layout
/// and converts / reverts the last word on an Option tap.
@MainActor
final class KeyboardMonitor {
    var onLayoutChanged: (() -> Void)?
    var onToggleAutoSwitch: (() -> Void)?
    var onToggleSwitchWhileTyping: (() -> Void)?
    var onToggleFixTypos: (() -> Void)?

    private let layouts = KeyboardLayouts()
    private let detector = LanguageDetector()
    private let settings = Settings.shared

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// Keys of the word currently being typed.
    private var buffer: [KeyStroke] = []
    /// Last finished word and the spaces typed after it (for manual conversion after a space).
    private var lastWord: [KeyStroke] = []
    private var lastWordTrailingSpaces = 0
    /// Last automatic conversion, kept until the next key press so an Option tap can undo it.
    private var lastAutoConversion: AutoConversion?
    /// What already happened to the word in `buffer`.
    private var wordState: WordState = .untouched

    private var optionTapCandidate = false
    /// Backspace after a switch is flagged once, not for every erased letter.
    private var backspaceFlagged = false
    private var optionDownTime: TimeInterval = 0
    /// A word typed right before the current one ("f" in "f ghbdtn", "herb" in "herb мой"), fixed together with it.
    private var precedingWord: PrecedingWord?
    /// Layout in which `lastWord` is shown on screen.
    private var lastWordLayoutID: String?
    /// What stands to the left of `lastWord` and of the word being typed.
    private var lastWordContext: Context = .start
    private var currentWordContext: Context = .start
    /// The words to the left of `lastWord` and of the word being typed, as shown.
    private var lastWordLeftWord: String?
    private var currentWordLeftWord: String?
    /// Layout in which `lastWord` was actually typed; converting back into it is an undo, not something to learn.
    private var lastWordTypedLayoutID: String?
    /// `lastWord` was converted automatically, so converting it back makes it an exception.
    private var lastWordAutoConverted = false
    /// `lastWord` was already converted (automatically or by the user); never flip it again.
    private var lastWordTouched = false
    /// Layout before Ctrl/Cmd+Space. If it is still the same at the next key, the shortcut opened something
    /// (Spotlight) instead of switching the layout, and the typing context belongs to another text field.
    private var layoutBeforeSwitchShortcut: String?
    /// Word learned by the last Option tap; forgotten if the user immediately converts it back.
    private var lastLearned: [String] = []

    private enum Context: Equatable {
        /// Beginning of the text, a new line or after ".", "!", "?".
        case start
        /// An acronym or a number: written the same in both languages.
        case neutral
        case language(String)
    }

    private static let syntheticMarker: Int64 = 0x4C53_5754
    private static let midWordLengths = 4...6
    private let eventSource = CGEventSource(stateID: .privateState)

    private struct AutoConversion {
        let original: String
        let converted: String
        let trailing: String
        let fromLayoutID: String
        /// The word added to exceptions if the user undoes the conversion.
        let word: String
    }

    private struct PrecedingWord {
        let strokes: [KeyStroke]
        let layoutID: String
        let leftContext: Context
        /// The word before it, as shown: "plan" in "plan b".
        let leftWord: String?
    }

    /// How the preceding short word changes: "шт " → "in ".
    private struct WordChange {
        let original: String
        let converted: String

        /// Characters to erase: the word and the space after it.
        var length: Int { original.count + 1 }
    }

    private enum WordState {
        case untouched
        /// Layout was switched automatically while typing this word.
        case switchedWhileTyping(fromLayoutID: String, preceding: WordChange?)
        /// User undid the automatic switch with an Option tap; the word becomes an exception.
        case revertedByUser
        /// User converted the word manually; leave it alone.
        case manual
        /// User converted the word with Option while typing it; the final word is learned.
        case convertedByUser
    }

    private enum Key {
        static let space: UInt16 = 49
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let tab: UInt16 = 48
        static let delete: UInt16 = 51
        static let leftArrow: UInt16 = 123
        static let c: UInt16 = 8
        static let a: UInt16 = 0
        static let t: UInt16 = 17
        static let o: UInt16 = 31
        static let leftOption: Int64 = 58
        static let rightOption: Int64 = 61
        static let resetting: Set<UInt16> = [
            53, // escape
            117, // forward delete
            115, 119, 116, 121, // home, end, page up, page down
            123, 124, 125, 126, // arrows
        ]
    }

    var isRunning: Bool { tap != nil }

    var currentLanguage: String? { layouts.current?.language }

    // MARK: - Event tap

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<KeyboardMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetAll() }
        }
        return true
    }

    /// Returns true when the original event must be dropped.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            optionTapCandidate = false
            resetAll()
            return false
        default:
            break
        }

        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticMarker { return false }

        switch type {
        case .flagsChanged:
            handleFlagsChanged(event)
            return false
        case .keyDown:
            return handleKeyDown(event)
        default:
            return false
        }
    }

    // MARK: - Option tap

    /// A lone tap of Option (pressed and released with nothing else in between) converts / reverts the word.
    private func handleFlagsChanged(_ event: CGEvent) {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard keyCode == Key.leftOption || keyCode == Key.rightOption else {
            optionTapCandidate = false
            return
        }

        let flags = event.flags
        let now = ProcessInfo.processInfo.systemUptime
        if flags.contains(.maskAlternate) {
            optionTapCandidate = flags.intersection([.maskCommand, .maskControl, .maskShift]).isEmpty
            optionDownTime = now
            return
        }

        guard optionTapCandidate else { return }
        optionTapCandidate = false
        if now - optionDownTime < 0.5 {
            convertManually()
        }
    }

    // MARK: - Typing

    private func handleKeyDown(_ event: CGEvent) -> Bool {
        optionTapCandidate = false

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags

        if !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty {
            // ⌃⌥A / ⌃⌥T / ⌃⌥O toggle the modes from anywhere; the keystroke is swallowed.
            if flags.contains([.maskControl, .maskAlternate]), flags.intersection([.maskCommand, .maskShift]).isEmpty {
                switch keyCode {
                case Key.a: onToggleAutoSwitch?(); return true
                case Key.t: onToggleSwitchWhileTyping?(); return true
                case Key.o: onToggleFixTypos?(); return true
                default: break
                }
            }
            // Enter with a modifier sends the message in many chats: fix the word before it goes.
            if keyCode == Key.returnKey || keyCode == Key.enter {
                let swallowed = buffer.isEmpty ? false : finishWord(event: event, trailing: nil)
                resetAll()
                return swallowed
            }
            // Ctrl/Cmd(+Option)+Space switch the input source: keep the context so "шт" + switch + "english" is still fixed.
            if keyCode == Key.space {
                layoutBeforeSwitchShortcut = layoutBeforeSwitchShortcut ?? layouts.current?.id
            } else {
                resetAll()
            }
            return false
        }

        if let before = layoutBeforeSwitchShortcut {
            layoutBeforeSwitchShortcut = nil
            if before == layouts.current?.id { resetAll() }
        }
        if keyCode == Key.delete {
            if let auto = lastAutoConversion {
                DebugLog.flag("backspace right after auto-fix \(auto.original.debugDescription) → \(auto.converted.debugDescription)")
            } else if case .switchedWhileTyping(let fromLayoutID, _) = wordState, !backspaceFlagged,
                      let current = layouts.current, let from = layouts.layout(id: fromLayoutID) {
                backspaceFlagged = true
                DebugLog.flag("backspace after mid-word switch \(from.text(for: buffer).debugDescription) → \(current.text(for: buffer).debugDescription)")
            }
        }
        lastAutoConversion = nil
        if keyCode != Key.delete { backspaceFlagged = false }

        switch keyCode {
        case Key.delete:
            if !buffer.isEmpty {
                buffer.removeLast()
            } else if lastWordTrailingSpaces > 0 {
                lastWordTrailingSpaces -= 1
                if lastWordTrailingSpaces == 0 {
                    buffer = lastWord
                    lastWord = []
                    wordState = .manual
                    precedingWord = nil
                }
            } else {
                lastWord = []
            }
            return false

        case Key.space:
            if buffer.isEmpty {
                if !lastWord.isEmpty { lastWordTrailingSpaces += 1 }
                return false
            }
            return finishWord(event: event, trailing: " ")

        case Key.returnKey, Key.enter, Key.tab:
            let swallowed = buffer.isEmpty ? false : finishWord(event: event, trailing: nil)
            logShownLastWord()
            if keyCode != Key.tab { DebugLog.endSentence() }
            lastWord = []
            lastWordTrailingSpaces = 0
            // After Enter the cursor is on a new line (or the message is sent), so the replacement can't be undone.
            lastAutoConversion = nil
            return swallowed

        case _ where Key.resetting.contains(keyCode):
            resetAll()
            return false

        default:
            let stroke = KeyStroke(
                keyCode: keyCode,
                shift: flags.contains(.maskShift),
                capsLock: flags.contains(.maskAlphaShift)
            )
            let current = layouts.current
            if let character = current?.character(for: stroke),
               let scalar = character.unicodeScalars.first,
               !CharacterSet.controlCharacters.contains(scalar),
               !(0xF700...0xF8FF).contains(scalar.value) {
                if buffer.isEmpty {
                    let leftContext = contextAfterLastWord()
                    if !lastWord.isEmpty, lastWordTrailingSpaces == 1, !lastWordTouched, let lastWordLayoutID {
                        precedingWord = PrecedingWord(strokes: lastWord, layoutID: lastWordLayoutID,
                                                      leftContext: lastWordContext, leftWord: lastWordLeftWord)
                    } else {
                        precedingWord = nil
                    }
                    currentWordContext = leftContext
                    currentWordLeftWord = lastWordTrailingSpaces > 0
                        ? lastWordLayoutID.flatMap(layouts.layout(id:))?.text(for: lastWord) : nil
                    lastLearned = []
                    logShownLastWord()
                    lastWord = []
                    lastWordTrailingSpaces = 0
                    wordState = .untouched
                }
                buffer.append(stroke)
                return switchWhileTypingIfNeeded(lastCharacter: character)
            } else {
                resetAll()
            }
            return false
        }
    }

    /// Switches the layout as soon as the beginning of the word gives it away ("ghbd" → "прив").
    /// Returns true if the current key was swallowed: it is retyped as part of the converted text.
    private func switchWhileTypingIfNeeded(lastCharacter: String) -> Bool {
        if DebugLog.isEnabled, Self.midWordLengths.contains(buffer.count), let current = layouts.current {
            let other = layouts.counterpart(of: current)
            DebugLog.write("mid-word \(current.text(for: buffer).debugDescription) → \(other.map { $0.text(for: buffer) }.debugDescription) state=\(wordState) auto=\(settings.autoSwitchEnabled) whileTyping=\(settings.switchWhileTyping) excluded=\(isFrontmostAppExcluded) app=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
        }
        guard
            case .untouched = wordState,
            settings.autoSwitchEnabled, settings.switchWhileTyping,
            Self.midWordLengths.contains(buffer.count),
            !isFrontmostAppExcluded,
            let current = layouts.current,
            let other = layouts.counterpart(of: current)
        else { return false }

        let typed = current.text(for: buffer)
        let converted = other.text(for: buffer)
        guard
            !settings.isExceptionPrefix(typed),
            detector.shouldConvertPrefix(
                typed: typed, typedLanguage: current.language,
                alternative: converted, alternativeLanguage: other.language
            )
        else {
            DebugLog.write("  keep: exceptionPrefix=\(settings.isExceptionPrefix(typed))")
            return false
        }
        DebugLog.write("  switch to \(other.id)")

        // The current key is not on screen yet, so erase one character less.
        let preceding = precedingWordChange(from: current, to: other)
        pressBackspace(times: typed.count - lastCharacter.count + (preceding?.length ?? 0))
        type((preceding.map { $0.converted + " " } ?? "") + converted)
        other.select()
        onLayoutChanged?()
        wordState = .switchedWhileTyping(fromLayoutID: current.id, preceding: preceding)
        if let preceding {
            currentWordContext = .language(other.language)
            DebugLog.replaceLastShownWord(with: preceding.converted)
        }
        return true
    }

    private func isFrequentShortWord(_ text: String, in layout: KeyboardLayout) -> Bool {
        CommonWords.function[layout.language]?.contains(text.lowercased()) == true
    }

    /// The word before the current one is a number ("5 шт", "10 кг").
    private var followsNumber: Bool {
        guard let preceding = precedingWord, let layout = layouts.layout(id: preceding.layoutID) else { return false }
        return layout.text(for: preceding.strokes).contains(where: \.isNumber)
    }

    /// Text before the word that is about to be typed: the language of the last word, or a sentence start.
    private func contextAfterLastWord() -> Context {
        guard !lastWord.isEmpty, lastWordTrailingSpaces > 0,
              let layout = lastWordLayoutID.flatMap(layouts.layout(id:)) else { return .start }
        let text = layout.text(for: lastWord)
        if let last = text.last, ".!?…".contains(last) { return .start }
        if Self.isNeutral(text) { return .neutral }
        return .language(layout.language)
    }

    /// Acronyms and numbers ("RU", "API", "2025") are written the same in Russian and English text,
    /// so they say nothing about the language around them.
    private static func isNeutral(_ text: String) -> Bool {
        let core = text.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        let letters = core.filter(\.isLetter)
        if core.contains(where: \.isNumber) { return true }
        return letters.count >= 2 && letters.allSatisfy(\.isUppercase)
    }

    /// The word right before the current one, if it was typed in layout `from` but belongs to `to`, like the current word.
    /// - Frequent short words go with the next word: "шт english" → "in english", "f ghbdtn" → "а привет", but "a" stays.
    /// - Other words that are valid in both languages need context on the left too: the other language or
    ///   a sentence start. "herb мой" → "руки мой", "мой herb иди" → "мой руки иди", but "много рук github" stays.
    private func precedingWordChange(from: KeyboardLayout, to: KeyboardLayout) -> WordChange? {
        guard let preceding = precedingWord, preceding.layoutID == from.id else { return nil }
        let original = from.text(for: preceding.strokes)
        let converted = to.text(for: preceding.strokes)
        guard
            !settings.isException(original),
            !CommonWords.keepAsIs.contains(original.lowercased()),
            !original.contains(where: \.isNumber)
        else { return nil }

        let change = WordChange(original: original, converted: converted)
        if isFrequentShortWord(converted, in: to), !isFrequentShortWord(original, in: from) {
            return change
        }

        // A word unknown in both languages goes with the next word if it looks more like that language: "ящтф app" → "zona app".
        if detector.isLikelierUnknownWord(typed: original, typedLanguage: from.language,
                                          alternative: converted, alternativeLanguage: to.language) {
            return change
        }

        guard preceding.leftContext != .language(from.language) else { return nil }
        let core = converted.trimmingCharacters(in: .punctuationCharacters)
        guard core.count >= 2, detector.isText(core, language: to.language) else { return nil }
        return change
    }

    /// Called on a word boundary. Converts the word if needed; returns true if the boundary key was swallowed.
    private func finishWord(event: CGEvent, trailing: String?) -> Bool {
        let word = buffer
        if DebugLog.isEnabled, let current = layouts.current {
            DebugLog.write("word \(current.text(for: word).debugDescription) in \(current.id) state=\(wordState) trailing=\(trailing.debugDescription) preceding=\(precedingWord.map { "\(layouts.layout(id: $0.layoutID)?.text(for: $0.strokes) ?? "?") in \($0.layoutID) left=\($0.leftContext)" } ?? "nil") context=\(currentWordContext)")
        }
        buffer = []
        lastWord = word
        lastWordTrailingSpaces = trailing == nil ? 0 : 1
        lastWordLayoutID = layouts.current?.id
        lastWordTypedLayoutID = lastWordLayoutID
        lastWordContext = currentWordContext
        lastWordLeftWord = currentWordLeftWord
        lastWordTouched = false
        lastWordAutoConverted = false

        let state = wordState
        wordState = .untouched
        switch state {
        case .untouched:
            break
        case .switchedWhileTyping(let fromLayoutID, let preceding):
            lastWordTouched = true
            lastWordTypedLayoutID = fromLayoutID
            lastWordAutoConverted = true
            // Already converted; keep it undoable with an Option tap right after the boundary.
            if let current = layouts.current, let from = layouts.layout(id: fromLayoutID) {
                let original = from.text(for: word)
                let shown = current.text(for: word)
                if detector.isMistakenSwitch(shown: shown, shownLanguage: current.language,
                                             original: original, originalLanguage: from.language) {
                    DebugLog.flag("self-revert of mid-word switch \(shown.debugDescription) → \(original.debugDescription)")
                    // The start looked like the other language, but the whole word is in the original one.
                    pressBackspace(times: shown.count + (preceding?.length ?? 0))
                    type((preceding.map { $0.original + " " } ?? "") + original)
                    if let preceding { DebugLog.replaceLastShownWord(with: preceding.original) }
                    if let copy = event.copy() { post(copy) }
                    from.select()
                    onLayoutChanged?()
                    lastWordLayoutID = from.id
                    lastWordAutoConverted = false
                    if preceding != nil { lastWordContext = .language(from.language) }
                    return true
                }
                let polished = polish(shown, strokes: word, in: current)
                lastAutoConversion = AutoConversion(
                    original: (preceding.map { $0.original + " " } ?? "") + original,
                    converted: (preceding.map { $0.converted + " " } ?? "") + polished,
                    trailing: trailing ?? "", fromLayoutID: fromLayoutID, word: original
                )
                if polished != shown {
                    DebugLog.write("  polish \(shown.debugDescription) → \(polished.debugDescription)")
                    pressBackspace(times: shown.count)
                    type(polished)
                    if let copy = event.copy() { post(copy) }
                    return true
                }
            }
            return false
        case .revertedByUser:
            lastWordTouched = true
            if let current = layouts.current { settings.addException(current.text(for: word)) }
            return false
        case .manual:
            lastWordTouched = true
            return false
        case .convertedByUser:
            lastWordTouched = true
            if let current = layouts.current { learn(current.text(for: word), language: current.language) }
            return false
        }
        guard
            settings.autoSwitchEnabled,
            !isFrontmostAppExcluded,
            let current = layouts.current,
            let other = layouts.counterpart(of: current)
        else {
            DebugLog.write("  skip: auto=\(settings.autoSwitchEnabled) excluded=\(isFrontmostAppExcluded) app=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
            return false
        }

        let typed = current.text(for: word)
        guard !settings.isException(typed) else {
            DebugLog.write("  skip: exception")
            return false
        }

        guard let unpolished = conversion(of: word, from: current, to: other) else {
            let fixed = fixPrecedingWord(before: typed, in: current, event: event, trailing: trailing)
                || fixLoneLetter(before: typed, in: current, event: event, trailing: trailing)
            DebugLog.write("  keep word; fixed preceding=\(fixed)")
            if fixed { return true }
            let polished = polish(typed, strokes: word, in: current)
            guard polished != typed else { return false }
            DebugLog.write("  polish \(typed.debugDescription) → \(polished.debugDescription)")
            pressBackspace(times: typed.count)
            type(polished)
            if let copy = event.copy() { post(copy) }
            lastWordTouched = true
            lastAutoConversion = AutoConversion(
                original: typed, converted: polished,
                trailing: trailing ?? "", fromLayoutID: current.id, word: typed
            )
            return true
        }
        let converted = polish(unpolished, strokes: word, in: other)
        DebugLog.write("  convert → \(converted.debugDescription)")

        // Order matters: delete the wrong word, type the right one, then replay the original boundary key.
        let preceding = precedingWordChange(from: current, to: other)
        pressBackspace(times: typed.count + (preceding?.length ?? 0))
        type((preceding.map { $0.converted + " " } ?? "") + converted)
        if let preceding { DebugLog.replaceLastShownWord(with: preceding.converted) }
        if let copy = event.copy() { post(copy) }

        other.select()
        onLayoutChanged?()
        lastWordLayoutID = other.id
        lastWordTouched = true
        lastWordAutoConverted = true
        if preceding != nil { lastWordContext = .language(other.language) }
        lastAutoConversion = AutoConversion(
            original: (preceding.map { $0.original + " " } ?? "") + typed,
            converted: (preceding.map { $0.converted + " " } ?? "") + converted,
            trailing: trailing ?? "", fromLayoutID: current.id, word: typed
        )
        return true
    }

    /// The word is fine, but the word before it was typed in the other layout and left as is
    /// because it is also valid there: "шт english" → "in english". Returns true if the boundary key was swallowed.
    private func fixPrecedingWord(before typed: String, in current: KeyboardLayout, event: CGEvent, trailing: String?) -> Bool {
        guard
            let other = layouts.counterpart(of: current),
            detector.isText(typed.trimmingCharacters(in: .punctuationCharacters), language: current.language),
            let preceding = precedingWordChange(from: other, to: current)
        else { return false }

        pressBackspace(times: typed.count + preceding.length)
        type(preceding.converted + " " + typed)
        if let copy = event.copy() { post(copy) }
        lastWordContext = .language(current.language)
        lastAutoConversion = AutoConversion(
            original: preceding.original + " " + typed,
            converted: preceding.converted + " " + typed,
            trailing: trailing ?? "", fromLayoutID: current.id, word: preceding.original
        )
        return true
    }

    /// A one-letter word that is not a word in its own language but is one in the other: "RU b EN" → "RU и EN",
    /// "RU b english" → "RU и english", "привет b english" → "привет и english".
    /// Needed on the left: an acronym, a number or the other language — or acronyms on both sides.
    /// A word in its own language on the left keeps it ("plan b"), and so does a text start ("b careful", "r u ok"),
    /// except for letters that are never a word on their own there ("The Kot, f The Kot" → "The Kot, а The Kot").
    /// Returns true if the boundary key was swallowed.
    private func fixLoneLetter(before typed: String, in current: KeyboardLayout, event: CGEvent, trailing: String?) -> Bool {
        guard
            let preceding = precedingWord, preceding.strokes.count == 1, preceding.layoutID == current.id,
            let other = layouts.counterpart(of: current),
            let original = current.character(for: preceding.strokes[0]),
            preceding.leftContext == .neutral || preceding.leftContext == .language(other.language)
                || (preceding.leftContext == .start && Self.isNeutral(typed))
                || Self.neverAlone[current.language]?.contains(original.lowercased()) == true
                || isConjunctionBetweenWords(original, leftWord: preceding.leftWord, next: typed),
            let converted = other.character(for: preceding.strokes[0]),
            isFrequentShortWord(converted, in: other), !isFrequentShortWord(original, in: current),
            !settings.isException(original)
        else { return false }

        pressBackspace(times: typed.count + 2)
        type(converted + " " + typed)
        if let copy = event.copy() { post(copy) }
        lastAutoConversion = AutoConversion(
            original: original + " " + typed,
            converted: converted + " " + typed,
            trailing: trailing ?? "", fromLayoutID: current.id, word: original
        )
        return true
    }

    /// Letters that stand alone in their language almost never, while the other layout gives a frequent word:
    /// "f" → "а", "j" → "о". Not "z" ("gen z"), "b" ("plan b"), "c", "d", "r" and the like.
    private static let neverAlone: [String: Set<String>] = ["en": ["f", "j"]]

    /// "b" between two words is "и" ("Zona b Happ" → "Zona и Happ"), unless the word before names a variant
    /// ("plan b", "vitamin b"). Single letters and symbols around it keep it: "x b y", "c++ b java", "- b API".
    private func isConjunctionBetweenWords(_ letter: String, leftWord: String?, next: String) -> Bool {
        guard letter.lowercased() == "b", let leftWord else { return false }
        // Names and identifiers count as words too: "bdui b main-page-frontend".
        func isWord(_ text: String) -> Bool {
            text.filter(\.isLetter).count >= 2 && text.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
        }
        let left = Self.wordCore(leftWord), right = Self.wordCore(next)
        return isWord(left) && isWord(right) && !Self.letterVariantWords.contains(left.lowercased())
    }

    private static let letterVariantWords: Set<String> = [
        "plan", "vitamin", "type", "class", "grade", "option", "side", "level", "part", "section", "point", "group",
        "model", "team", "version", "variant", "tier", "category", "appendix", "figure", "step", "stage", "block",
        "sheet", "row", "column", "page", "room", "gate", "terminal", "hall", "track", "line", "size", "cup", "zone",
        "series", "batch", "unit", "case", "item", "phase", "list", "drive", "lane", "floor", "building", "platform",
    ]

    /// Small fixes of a word in its final layout:
    /// - a comma or full stop typed from the other layout: "пирогб" → "пирог,", "приветю" → "привет.";
    /// - two capitals at the start: "ПРивет" → "Привет", "HEllo" → "Hello".
    private func polish(_ text: String, strokes: [KeyStroke], in layout: KeyboardLayout) -> String {
        var text = text
        if let other = layouts.counterpart(of: layout), let last = strokes.last, strokes.count >= 3,
           let typedLast = layout.character(for: last), typedLast.allSatisfy(\.isLetter),
           let punctuation = other.character(for: last), [",", "."].contains(punctuation),
           !detector.isText(text, language: layout.language) {
            let stem = layout.text(for: Array(strokes.dropLast()))
            if stem == String(text.dropLast()), detector.isWord(stem, language: layout.language) {
                text = stem + punctuation
            }
        }
        let characters = Array(text)
        let letters = characters.prefix { $0.isLetter }
        if letters.count >= 4, letters[0].isUppercase, letters[1].isUppercase,
           letters.dropFirst(2).allSatisfy(\.isLowercase) {
            let fixed = String(letters[0]) + String(letters[1]).lowercased() + String(characters.dropFirst(2))
            if detector.isText(String(fixed.prefix(letters.count)), language: layout.language) { text = fixed }
        }
        return text
    }

    /// Text to replace the word with, or nil if it was typed in the right layout.
    /// Trailing punctuation is tried both converted ("rjvgm.nth" → "компьютер") and kept as is ("ghbdtn," → "привет,").
    private func conversion(of word: [KeyStroke], from current: KeyboardLayout, to other: KeyboardLayout) -> String? {
        let typed = current.text(for: word)
        let converted = other.text(for: word)
        if detector.shouldConvert(typed: typed, typedLanguage: current.language,
                                  alternative: converted, alternativeLanguage: other.language)
            || detector.isMistypedUnit(typed: typed, typedLanguage: current.language,
                                       alternative: converted, alternativeLanguage: other.language) {
            return converted
        }
        // A rare word that is a frequent short word in the other layout: "tot" → "еще", "ye" → "ну", "шт" → "in".
        // Short ALL-CAPS words are acronyms ("DJ" is not "ВО"). After a number it is a unit: "5 шт", not "5 in".
        let letters = typed.filter(\.isLetter)
        let isAcronym = letters.count >= 2 && letters.allSatisfy(\.isUppercase)
        if word.count >= 2, !isAcronym, !followsNumber, isFrequentShortWord(converted, in: other),
           !isFrequentShortWord(typed, in: current), !CommonWords.keepAsIs.contains(typed.lowercased()) {
            return converted
        }

        // A comma or full stop typed from the wrong layout after a word that is wrong too: "ьфсб" → "mac,".
        if word.count >= 3, let last = word.last, current.character(for: last)?.allSatisfy(\.isLetter) == true,
           let punctuation = other.character(for: last), [",", "."].contains(punctuation),
           !detector.isText(typed, language: current.language) {
            let stem = Array(word.dropLast())
            let stemConverted = other.text(for: stem)
            if detector.shouldConvert(typed: current.text(for: stem), typedLanguage: current.language,
                                      alternative: stemConverted, alternativeLanguage: other.language) {
                return stemConverted + punctuation
            }
        }

        var stem = word
        var tail = ""
        while let last = stem.last, let character = current.character(for: last),
              character.unicodeScalars.allSatisfy({ CharacterSet.punctuationCharacters.union(.symbols).contains($0) }) {
            tail = character + tail
            stem.removeLast()
        }
        guard !tail.isEmpty, !stem.isEmpty else { return nil }

        let stemConverted = other.text(for: stem)
        guard detector.shouldConvert(typed: current.text(for: stem), typedLanguage: current.language,
                                     alternative: stemConverted, alternativeLanguage: other.language)
            || detector.isMistypedUnit(typed: current.text(for: stem), typedLanguage: current.language,
                                       alternative: stemConverted, alternativeLanguage: other.language)
        else { return nil }
        return stemConverted + tail
    }

    /// The last word can't change any more: a new word started, or Enter / a click ended the text.
    private func logShownLastWord() {
        guard DebugLog.isEnabled, let layout = lastWordLayoutID.flatMap(layouts.layout(id:)) else { return }
        DebugLog.shownWord(layout.text(for: lastWord))
    }

    // MARK: - Manual conversion

    private func convertManually() {
        if let auto = lastAutoConversion {
            DebugLog.flag("Option undid auto-fix \(auto.original.debugDescription) → \(auto.converted.debugDescription)")
            lastAutoConversion = nil
            pressBackspace(times: auto.converted.count + auto.trailing.count)
            type(auto.original + auto.trailing)
            // "шт english" → "in english" undone: the word before is "шт" again.
            let originalWords = auto.original.split(separator: " ")
            if originalWords.count == 2 { DebugLog.replaceLastShownWord(with: String(originalWords[0])) }
            settings.addException(auto.word)
            // If the replacement came from a learned word, that word was wrong: forget it. When only the word
            // before was fixed ("шт english"), the last word was typed as is and stays learned.
            if let replaced = auto.converted.split(separator: " ").last,
               replaced != auto.original.split(separator: " ").last {
                settings.forget(replaced.trimmingCharacters(in: .punctuationCharacters.union(.symbols)))
            }
            layouts.layout(id: auto.fromLayoutID)?.select()
            lastWordLayoutID = auto.fromLayoutID
            lastWordTouched = true
            onLayoutChanged?()
            return
        }

        guard let current = layouts.current, let other = layouts.counterpart(of: current) else { return }

        if buffer.isEmpty && lastWord.isEmpty {
            // Nothing typed since the last click / arrow / shortcut: the user may have selected text instead.
            convertSelection()
            return
        }

        if !buffer.isEmpty {
            if case .switchedWhileTyping(_, let preceding) = wordState {
                DebugLog.flag("Option undid mid-word switch \(current.text(for: buffer).debugDescription) → \(other.text(for: buffer).debugDescription)")
                // Undo the switch made while typing, including the short word converted with it.
                pressBackspace(times: current.text(for: buffer).count + (preceding?.length ?? 0))
                type((preceding.map { $0.original + " " } ?? "") + other.text(for: buffer))
                if let preceding { DebugLog.replaceLastShownWord(with: preceding.original) }
                wordState = .revertedByUser
            } else {
                let fixed = Self.convert(buffer, from: current, to: other)
                DebugLog.flag("Option fixed a word being typed (missed?) \(current.text(for: buffer).debugDescription) → \(fixed.debugDescription)")
                pressBackspace(times: current.text(for: buffer).count)
                type(fixed)
                // A second tap takes the first one back: nothing to learn then.
                if case .convertedByUser = wordState { wordState = .manual } else { wordState = .convertedByUser }
            }
            other.select()
        } else {
            // The word may be shown in a layout other than the current one (switched after typing it).
            let source = lastWordLayoutID.flatMap(layouts.layout(id:)) ?? current
            guard let target = layouts.counterpart(of: source) else { return }
            let spaces = String(repeating: " ", count: lastWordTrailingSpaces)
            pressBackspace(times: source.text(for: lastWord).count + lastWordTrailingSpaces)
            type(Self.convert(lastWord, from: source, to: target) + spaces)
            lastWordLayoutID = target.id
            lastWordTouched = true
            if target.id == lastWordTypedLayoutID {
                // Back to the keys as typed: an undo, not a word to learn ("ghbdtn" was meant).
                DebugLog.flag("Option undid fix of the last word \(source.text(for: lastWord).debugDescription) → \(target.text(for: lastWord).debugDescription)")
                if lastWordAutoConverted { settings.addException(target.text(for: lastWord)) }
                settings.forget(Self.wordCore(source.text(for: lastWord)))
                lastLearned = []
            } else {
                DebugLog.flag("Option fixed the last word (missed?) \(source.text(for: lastWord).debugDescription) → \(Self.convert(lastWord, from: source, to: target).debugDescription)")
                settings.removeException(source.text(for: lastWord))
                learn(target.text(for: lastWord), language: target.language)
            }
            target.select()
        }
        onLayoutChanged?()
    }

    /// The keys in the other layout, except for "." and "," between digits: "14.51%" → "14.51$", not "14&51$".
    private static func convert(_ strokes: [KeyStroke], from source: KeyboardLayout, to target: KeyboardLayout) -> String {
        let typed = strokes.map { source.character(for: $0) ?? "" }
        return strokes.indices.map { index in
            let character = typed[index]
            if [".", ","].contains(character), index > 0, index < strokes.count - 1,
               typed[index - 1].allSatisfy(\.isNumber), typed[index + 1].allSatisfy(\.isNumber),
               !typed[index - 1].isEmpty, !typed[index + 1].isEmpty {
                return character
            }
            return target.character(for: strokes[index]) ?? ""
        }.joined()
    }

    /// Remembers a word the user fixed by hand, so next time it is fixed automatically ("ltgkjq" → "деплой").
    /// Pressing Option again right away means "changed my mind": the word is forgotten and nothing new is learned,
    /// otherwise the original nonsense ("лгиуктуеуы") would be remembered as a real word.
    private func learn(_ text: String, language: String) {
        if !lastLearned.isEmpty {
            lastLearned.forEach(settings.forget)
            lastLearned = []
            return
        }
        // An address or an identifier is learned part by part: "rkzntsv@gmail.com" → "rkzntsv", "gmail".
        let parts = Self.wordCore(text).split { !$0.isLetter && $0 != "-" }.map(String.init)
        for part in parts where part.count >= 2 && !detector.isText(part, language: language) {
            settings.learn(part)
            lastLearned.append(part)
        }
    }

    private static func wordCore(_ text: String) -> String {
        text.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
    }

    // MARK: - Selection

    private static let maxSelectionLength = 5000

    private func convertSelection() {
        switch selectedTextViaAccessibility() {
        case .text(let text):
            replaceSelection(text)
        case .empty:
            return
        case .unsupported:
            selectedTextViaClipboard { [weak self] text in self?.replaceSelection(text) }
        }
    }

    /// Types the converted text over the selection and selects it again, so another Option tap converts it back.
    private func replaceSelection(_ text: String) {
        guard text.count <= Self.maxSelectionLength, let (converted, target) = layouts.convertText(text),
              converted != text else { return }
        type(converted)
        pressKey(Key.leftArrow, flags: .maskShift, times: converted.count)
        target.select()
        onLayoutChanged?()
    }

    private enum SelectionResult {
        case text(String)
        case empty
        /// The app does not expose its selection through Accessibility (browsers, Electron apps).
        case unsupported
    }

    private func selectedTextViaAccessibility() -> SelectionResult {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return .unsupported }

        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = selected as? String
        else { return .unsupported }
        return text.isEmpty ? .empty : .text(text)
    }

    /// Copies the selection with Cmd+C and restores the previous clipboard contents afterwards.
    private func selectedTextViaClipboard(_ completion: @escaping @MainActor (String) -> Void) {
        let pasteboard = NSPasteboard.general
        let saved = (pasteboard.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        let changeCount = pasteboard.changeCount
        pressKey(Key.c, flags: .maskCommand)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated {
                let copied = pasteboard.changeCount != changeCount ? pasteboard.string(forType: .string) : nil
                if pasteboard.changeCount != changeCount {
                    pasteboard.clearContents()
                    pasteboard.writeObjects(saved)
                }
                if let copied, !copied.isEmpty { completion(copied) }
            }
        }
    }

    func resetAll() {
        if !buffer.isEmpty || !lastWord.isEmpty { DebugLog.write("reset context") }
        // Converted with Option and then left with a click or a shortcut: still a word to learn.
        if case .convertedByUser = wordState, !buffer.isEmpty, let current = layouts.current {
            learn(current.text(for: buffer), language: current.language)
        }
        if DebugLog.isEnabled {
            logShownLastWord()
            if let current = layouts.current { DebugLog.shownWord(current.text(for: buffer)) }
            DebugLog.endSentence()
        }
        buffer = []
        lastWord = []
        lastWordTrailingSpaces = 0
        lastAutoConversion = nil
        wordState = .untouched
        precedingWord = nil
        lastWordLayoutID = nil
        lastWordContext = .start
        currentWordContext = .start
        lastWordLeftWord = nil
        currentWordLeftWord = nil
        lastWordTouched = false
        lastWordTypedLayoutID = nil
        lastWordAutoConverted = false
        layoutBeforeSwitchShortcut = nil
        lastLearned = []
    }

    private var isFrontmostAppExcluded: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return settings.isExcluded(id)
    }

    // MARK: - Synthetic input

    private func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
        event.post(tap: .cghidEventTap)
    }

    private func pressBackspace(times: Int) {
        // Spotlight and address bars complete the word inline: the suggestion after the cursor is selected,
        // and the first Backspace only removes it, leaving a letter of the typed word behind.
        let completion = times > 0 && focusedFieldHasSelection() ? 1 : 0
        if DebugLog.isEnabled, times > 0 { DebugLog.write("  erase \(times)+\(completion) in \(Self.focusedField().map { "\($0.text.debugDescription) selection=\($0.selection.location),\($0.selection.length) app=\($0.app)" } ?? "?")") }
        // Spotlight drops Backspaces sent in a row ("нфт" erased three times → "нф"). The typed text is selected
        // through Accessibility there instead, and the replacement typed next goes over it.
        if times > 0, completion == 0, selectBeforeCursorInSpotlight(times) {
            DebugLog.write("  selected \(times) in Spotlight")
            return
        }
        pressKey(Key.delete, times: times + completion)
    }

    private static let spotlightIDs: Set<String> = ["com.apple.Spotlight", "com.apple.campo"]

    private func selectBeforeCursorInSpotlight(_ count: Int) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.05)
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, Self.spotlightIDs.contains(id)
        else { return false }
        var value: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetValue(value as! AXValue, .cfRange, &range),
              range.length == 0, range.location >= count
        else { return false }
        var wanted = CFRange(location: range.location - count, length: count)
        guard let newValue = AXValueCreate(.cfRange, &wanted),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, newValue) == .success
        else { return false }
        // Make sure Spotlight took it; otherwise fall back to Backspace.
        var check: CFTypeRef?
        var applied = CFRange()
        return AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &check) == .success
            && check.map { AXValueGetValue($0 as! AXValue, .cfRange, &applied) } == true
            && applied.location == wanted.location && applied.length == wanted.length
    }

    /// For the debug log: what the focused field shows and which app owns it. Spotlight is not the frontmost app,
    /// so this is the only way to tell what happened there.
    private static func focusedField() -> (app: String, text: String, selection: CFRange)? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.05)
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid \(pid)"
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
        var range = CFRange(location: -1, length: 0)
        var rangeValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
           let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() {
            AXValueGetValue(rangeValue as! AXValue, .cfRange, &range)
        }
        // Only the end of long texts: enough to see the word just fixed.
        let text = String(((value as? String) ?? "?").suffix(60))
        return (app, text, range)
    }

    private func focusedFieldHasSelection() -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return false }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return false }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) && range.length > 0
    }

    private func pressKey(_ keyCode: UInt16, flags: CGEventFlags = [], times: Int = 1) {
        for _ in 0..<times {
            for keyDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(keyCode), keyDown: keyDown) else { continue }
                event.flags = flags
                post(event)
            }
        }
    }

    private func type(_ text: String) {
        if DebugLog.isEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard let field = Self.focusedField() else { return }
                DebugLog.write("  field after typing \(text.debugDescription): \(field.text.debugDescription) selection=\(field.selection.location),\(field.selection.length) app=\(field.app)")
            }
        }
        for character in text {
            let utf16 = Array(String(character).utf16)
            for keyDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: keyDown) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                post(event)
            }
        }
    }
}
