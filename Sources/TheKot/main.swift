import AppKit

MainActor.assumeIsolated {
    // `TheKot --probe ящтф zona`: print how the detector sees a Russian word and its English version.
    if let index = CommandLine.arguments.firstIndex(of: "--probe"), CommandLine.arguments.count > index + 2 {
        let detector = LanguageDetector()
        print(detector.explain(typed: CommandLine.arguments[index + 1], typedLanguage: "ru",
                               alternative: CommandLine.arguments[index + 2], alternativeLanguage: "en"))
        exit(0)
    }
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
