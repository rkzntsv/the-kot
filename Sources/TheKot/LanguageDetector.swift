import AppKit

/// Decides whether a word was typed in the wrong layout using the system spell checker dictionaries.
@MainActor
final class LanguageDetector {
    private let checker = NSSpellChecker.shared
    private let settings = Settings.shared
    private var languageCache: [String: String] = [:]
    private var completionLanguageCache: [String: String] = [:]

    func isAvailable(_ language: String) -> Bool {
        spellLanguage(for: language) != nil
    }

    /// Returns true when `typed` looks wrong for `typedLanguage` while `alternative` is a real word in `alternativeLanguage`.
    func shouldConvert(typed: String, typedLanguage: String, alternative: String, alternativeLanguage: String) -> Bool {
        if let (typed, alternative) = Self.withoutSharedLead(typed, alternative) {
            return shouldConvert(typed: typed, typedLanguage: typedLanguage, alternative: alternative, alternativeLanguage: alternativeLanguage)
        }
        if let parts = Self.snakeCaseParts(typed, alternative) {
            return parts.allSatisfy { isText($0.alternative, language: alternativeLanguage) }
                && !parts.contains { isText($0.typed, language: typedLanguage) }
        }
        let typedCore = core(of: typed)
        let alternativeCore = core(of: alternative)
        guard
            typedCore.count >= 2, alternativeCore.count >= 2,
            // Both come from the same keys. If the alternative lost more characters to trimming, they are letters
            // in the typed word: "рубю" is not "he,." → "he".
            alternativeCore.count >= typedCore.count,
            !typed.contains(where: \.isNumber),
            alternativeCore.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "-" }),
            !CommonWords.keepAsIs.contains(typedCore.lowercased())
        else { return false }

        // Short ALL-CAPS words are acronyms: convert only into a known or learned one ("КГ" → "RU", "СВТ" → "CDN"),
        // keep known ones ("РФ", "API").
        if isAllCaps(typedCore) && typedCore.count < 4 {
            return (CommonWords.acronyms[alternativeLanguage]?.contains(alternativeCore.uppercased()) == true
                    || isLearned(alternativeCore, language: alternativeLanguage))
                && CommonWords.acronyms[typedLanguage]?.contains(typedCore.uppercased()) != true
        }

        if isText(typedCore, language: typedLanguage) { return false }
        if isText(alternativeCore, language: alternativeLanguage) { return true }

        // A typo: "ghbdnt" is "привнет", one letter away from "привет". Only for longer words, and only when the
        // typed text isn't a typo of a word in its own language ("teh" is close to "the", so it stays).
        return settings.fixTypos
            && alternativeCore.count >= 5 && alternativeCore.allSatisfy(\.isLetter)
            && hasCloseGuess(alternativeCore, language: alternativeLanguage)
            && !hasCloseGuess(typedCore, language: typedLanguage)
    }

    /// Mid-word check: no word in `typedLanguage` starts with `typed`, while words in `alternativeLanguage` start with `alternative`.
    func shouldConvertPrefix(typed: String, typedLanguage: String, alternative: String, alternativeLanguage: String) -> Bool {
        if let (typed, alternative) = Self.withoutSharedLead(typed, alternative) {
            return typed.count >= 2
                && shouldConvertPrefix(typed: typed, typedLanguage: typedLanguage, alternative: alternative, alternativeLanguage: alternativeLanguage)
        }
        let lowercased = typed.lowercased()
        guard
            !typed.contains(where: \.isNumber),
            alternative.allSatisfy({ $0.isLetter || $0 == "-" }),
            !CommonWords.keepAsIs.contains(where: { $0.hasPrefix(lowercased) })
        else { return false }

        if isPrefix(typed, language: typedLanguage) { return false }
        guard isPrefix(alternative, language: alternativeLanguage) else { return false }
        // A typo in the right layout can look like the start of a word in the other one ("rhei" for "thei" → "круш").
        // If the typed start is one letter away from the start of a real word, wait for the whole word instead.
        return !looksLikeTypoOfPrefix(typed, language: typedLanguage)
    }

    /// A number with a unit typed in the wrong layout: "32зч" → "32px", "5П" → "5G". The unit must be a known one
    /// in the other language and not one in the typed language ("5кг", "10к" stay).
    func isMistypedUnit(typed: String, typedLanguage: String, alternative: String, alternativeLanguage: String) -> Bool {
        let digits = typed.prefix { $0.isNumber }
        guard !digits.isEmpty, alternative.hasPrefix(digits) else { return false }
        let typedUnit = typed.dropFirst(digits.count).lowercased()
        let alternativeUnit = alternative.dropFirst(digits.count).lowercased()
        guard !typedUnit.isEmpty, typedUnit.allSatisfy(\.isLetter), alternativeUnit.allSatisfy(\.isLetter) else { return false }
        return CommonWords.units[alternativeLanguage]?.contains(alternativeUnit) == true
            && CommonWords.units[typedLanguage]?.contains(typedUnit) != true
    }

    /// "/ьсз" and "/mcp" start with the same "/": the check is about the rest.
    private static func withoutSharedLead(_ typed: String, _ alternative: String) -> (String, String)? {
        let shared = zip(typed, alternative).prefix { $0 == $1 && "/#@~$-".contains($0) }.count
        guard shared > 0 else { return nil }
        return (String(typed.dropFirst(shared)), String(alternative.dropFirst(shared)))
    }

    /// "рще_ещгкы" / "hot_tours": "_" is the same key in both layouts, so the parts are checked one by one.
    private static func snakeCaseParts(_ typed: String, _ alternative: String) -> [(typed: String, alternative: String)]? {
        guard typed.contains("_"), typed.filter({ $0 == "_" }).count == alternative.filter({ $0 == "_" }).count else { return nil }
        let typedParts = typed.split(separator: "_").map(String.init)
        let alternativeParts = alternative.split(separator: "_").map(String.init)
        guard typedParts.count >= 2, typedParts.count == alternativeParts.count,
              zip(typedParts, alternativeParts).allSatisfy({ $0.count == $1.count && $0.count >= 2 }) else { return nil }
        return Array(zip(typedParts, alternativeParts)).map { (typed: $0, alternative: $1) }
    }

    /// Whether a word switched while typing turned out wrong: it ended as nonsense, while the same keys make a word
    /// (or a typo of one) in the original layout. "reyu" looks like "кунг…", but "reyurn" is "return" with a typo.
    func isMistakenSwitch(shown: String, shownLanguage: String, original: String, originalLanguage: String) -> Bool {
        let shownCore = core(of: shown)
        let originalCore = core(of: original)
        guard !originalCore.isEmpty, !isText(shownCore, language: shownLanguage) else { return false }
        // Digits after a non-word: a password or a code ("Hfp;tdfn1" switched at "Hfp;" → "Разж").
        if shownCore.contains(where: \.isNumber) {
            return !isText(String(shownCore.prefix { $0.isLetter }), language: shownLanguage)
        }
        if isText(originalCore, language: originalLanguage) { return true }
        return settings.fixTypos && originalCore.count >= 5
            && !hasCloseGuess(shownCore, language: shownLanguage)
            && hasCloseGuess(originalCore, language: originalLanguage)
    }

    /// A word unknown in both languages (a name, a brand): "ящтф" / "zona". Decided by which version looks more
    /// like a word: "zon…" starts real English words, while nothing Russian starts with "ящт".
    /// Slang stays: "чекнуть" begins like Russian words, "xtryenm" doesn't.
    func isLikelierUnknownWord(typed: String, typedLanguage: String, alternative: String, alternativeLanguage: String) -> Bool {
        let typedCore = core(of: typed)
        let alternativeCore = core(of: alternative)
        guard
            typedCore.count >= 3, alternativeCore.count >= 3,
            typedCore.allSatisfy(\.isLetter), alternativeCore.allSatisfy(\.isLetter),
            !CommonWords.keepAsIs.contains(typedCore.lowercased()),
            !isText(typedCore, language: typedLanguage), !isText(alternativeCore, language: alternativeLanguage),
            !hasCloseGuess(typedCore, language: typedLanguage)
        else { return false }
        // The whole alternative must begin a real word ("zona" → "zonal"), and the typed one must break off early.
        return knownPrefixLength(alternativeCore, language: alternativeLanguage) == min(alternativeCore.count, 8)
            && knownPrefixLength(typedCore, language: typedLanguage) <= 2
    }

    /// Length of the longest beginning of `text` that some real word starts with.
    private func knownPrefixLength(_ text: String, language: String) -> Int {
        guard matchesScript(text, language: language) else { return 0 }
        for length in stride(from: min(text.count, 8), to: 0, by: -1) {
            if isPrefix(String(text.prefix(length)), language: language) { return length }
        }
        return 0
    }

    /// Diagnostics for `--probe`: what each check says about a word and its other-layout version.
    func explain(typed: String, typedLanguage: String, alternative: String, alternativeLanguage: String) -> String {
        func describe(_ text: String, _ language: String) -> String {
            let guesses = spellLanguage(for: language).map {
                checker.guesses(forWordRange: NSRange(location: 0, length: (text as NSString).length),
                                in: text, language: $0, inSpellDocumentWithTag: 0) ?? []
            } ?? []
            let completions = completions(of: text, language: language)
            return "\(text) [\(spellLanguage(for: language) ?? "no dictionary"), completions \(completionLanguage(for: language) ?? "none")]: word=\(isWord(text, language: language)) "
                + "text=\(isText(text, language: language)) prefix=\(isPrefix(text, language: language)) "
                + "knownPrefix=\(knownPrefixLength(text, language: language)) typoOfPrefix=\(looksLikeTypoOfPrefix(text, language: language)) "
                + "closeGuess=\(hasCloseGuess(text, language: language)) guesses=\(guesses.prefix(5)) completions=\(completions.prefix(5))"
        }
        return describe(typed, typedLanguage) + "\n" + describe(alternative, alternativeLanguage)
            + "\nshouldConvertPrefix=\(shouldConvertPrefix(typed: typed, typedLanguage: typedLanguage, alternative: alternative, alternativeLanguage: alternativeLanguage))"
            + " shouldConvert=\(shouldConvert(typed: typed, typedLanguage: typedLanguage, alternative: alternative, alternativeLanguage: alternativeLanguage))"
            + " likelierUnknown=\(isLikelierUnknownWord(typed: typed, typedLanguage: typedLanguage, alternative: alternative, alternativeLanguage: alternativeLanguage))"
            + "\navailable: \(checker.availableLanguages)"
    }

    /// Whether `prefix` is at most one edit away from the beginning of a word the spell checker suggests for it.
    private func looksLikeTypoOfPrefix(_ prefix: String, language: String) -> Bool {
        guard let spellLanguage = spellLanguage(for: language) else { return false }
        let word = prefix.lowercased()
        let guesses = checker.guesses(
            forWordRange: NSRange(location: 0, length: (word as NSString).length),
            in: word, language: spellLanguage, inSpellDocumentWithTag: 0
        ) ?? []
        // Only guesses at least as long as the prefix: "ghbd" → "hbd" is an abbreviation, not the word being typed.
        // A name of the same length doesn't count for a lowercase start: "еуфь" is not "Руфь", it is "team".
        return guesses.contains { guess in
            if prefix.first?.isLowercase == true, guess.first?.isUppercase == true, guess.count == prefix.count {
                return false
            }
            let guess = guess.lowercased()
            guard guess.count >= word.count else { return false }
            return Self.editDistance(word, String(guess.prefix(word.count))) <= 1 || Self.editDistance(word, guess) <= 1
        }
    }

    /// Whether `text` is a word, with the checks the spell checker lacks:
    /// - only letters, "-" and "'" — "to\" is not the word "to" (it is "ещё" typed in English);
    /// - 2–3 letter words must be common ("np", "ha", "сеч" pass the spell checker as abbreviations or rare forms);
    /// - hyphenated words are checked part by part ("из-за" yes, "bp-pf" no).
    func isText(_ text: String, language: String) -> Bool {
        guard text.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }) else { return false }
        if isLearned(text, language: language) { return true }
        if text.contains("-") {
            let parts = text.split(separator: "-").map(String.init)
            return !parts.isEmpty && parts.allSatisfy { isText($0, language: language) }
        }
        // Apostrophes don't make a short word real: "r'i" is "кэш" typed in English.
        if text.count <= 3 {
            return CommonWords.short[language]?.contains(text.lowercased()) == true
        }
        return isWord(text, language: language)
    }

    private func isPrefix(_ text: String, language: String) -> Bool {
        if isWord(text, language: language) { return true }
        if matchesScript(text, language: language), settings.isLearnedPrefix(text) { return true }
        let lowercased = text.lowercased()
        if CommonWords.known[language]?.contains(where: { $0.hasPrefix(lowercased) }) == true { return true }
        let text = isAllCaps(text) ? text.lowercased() : text
        return !completions(of: text, language: language).isEmpty
    }

    private func completions(of text: String, language: String) -> [String] {
        guard let completionLanguage = completionLanguage(for: language) else { return [] }
        return checker.completions(
            forPartialWordRange: NSRange(location: 0, length: (text as NSString).length),
            in: text, language: completionLanguage, inSpellDocumentWithTag: 0
        ) ?? []
    }

    private func isLearned(_ text: String, language: String) -> Bool {
        guard matchesScript(text, language: language) else { return false }
        return settings.isLearned(text) || CommonWords.known[language]?.contains(text.lowercased()) == true
    }

    /// Learned words are stored without a language; the alphabet tells which one they belong to.
    private func matchesScript(_ text: String, language: String) -> Bool {
        let cyrillic = text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        return language == "ru" ? cyrillic : !cyrillic
    }

    /// Whether the spell checker suggests a word at most one edit away (a missing, extra, wrong or swapped letter).
    private func hasCloseGuess(_ text: String, language: String) -> Bool {
        guard let spellLanguage = spellLanguage(for: language) else { return false }
        let word = text.lowercased()
        let guesses = checker.guesses(
            forWordRange: NSRange(location: 0, length: (word as NSString).length),
            in: word, language: spellLanguage, inSpellDocumentWithTag: 0
        ) ?? []
        // The spell checker sometimes suggests non-words and even accepts them ("пкфапфтф" for "пкфафтф"),
        // but such strings have no completions, while real words complete at least to themselves.
        return guesses.contains { guess in
            Self.editDistance(word, guess.lowercased()) <= 1 && isWord(guess, language: language)
                && !completions(of: guess, language: language).isEmpty
        }
    }

    /// Optimal string alignment distance: insertions, deletions, substitutions and adjacent swaps.
    private static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > 1 { return 2 }
        var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in stride(from: 1, through: a.count, by: 1) {
            for j in stride(from: 1, through: b.count, by: 1) {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
    }

    private func isAllCaps(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        return letters.count >= 2 && letters.allSatisfy(\.isUppercase)
    }

    /// Raw spell checker answer. Prefer `isText`, which also handles short words and punctuation.
    func isWord(_ word: String, language: String) -> Bool {
        guard let spellLanguage = spellLanguage(for: language) else { return false }
        // The spell checker accepts any ALL-CAPS word as an acronym, so "КУФВЬУ" would pass; check it in lowercase.
        let word = isAllCaps(word) ? word.lowercased() : word
        if language == "ru", !word.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) { return false }
        if language == "en", !word.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) { return false }
        let range = checker.checkSpelling(
            of: word, startingAt: 0, language: spellLanguage,
            wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        )
        return range.location == NSNotFound
    }

    private static let leadingPunctuation = CharacterSet(charactersIn: "\"'«„“(")
    private static let trailingPunctuation = CharacterSet(charactersIn: ".,!?;:'\")»”…")

    /// Strips the punctuation that commonly surrounds a word: "привет," → "привет", "(hello)" → "hello".
    /// Rare characters stay, because in the other layout they are letters: "to\" is "ещё", ",fu" is "баг".
    private func core(of text: String) -> String {
        var result = Substring(text)
        while let first = result.unicodeScalars.first, Self.leadingPunctuation.contains(first) { result = result.dropFirst() }
        while let last = result.unicodeScalars.last, Self.trailingPunctuation.contains(last) { result = result.dropLast() }
        return String(result)
    }

    private func spellLanguage(for language: String) -> String? {
        if let cached = languageCache[language] { return cached }
        let available = checker.availableLanguages
        let match = available.first { $0 == language } ?? available.first { $0.hasPrefix(language + "_") }
        if let match { languageCache[language] = match }
        return match
    }

    /// Inside an app bundle the generic "en" dictionary gives no completions at all (macOS 27), while "en_GB" does;
    /// from the command line both work. Regional variants go first so the app and the command-line tests agree,
    /// and a variant is used only if it actually completes a common beginning.
    private func completionLanguage(for language: String) -> String? {
        if let cached = completionLanguageCache[language] { return cached }
        let candidates = checker.availableLanguages.filter { $0.hasPrefix(language + "_") }
            + [spellLanguage(for: language)].compactMap { $0 }
        let sample = Self.completionSamples[language] ?? ""
        let match = candidates.first { candidate in
            !(checker.completions(
                forPartialWordRange: NSRange(location: 0, length: (sample as NSString).length),
                in: sample, language: candidate, inSpellDocumentWithTag: 0
            ) ?? []).isEmpty
        } ?? candidates.first
        if let match { completionLanguageCache[language] = match }
        return match
    }

    private static let completionSamples = ["en": "hel", "ru": "прив"]
}
