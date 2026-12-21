import CoreGraphics

/// Stands in for the text field: applies the events the monitor posts.
@MainActor enum Screen {
    static var text = ""

    static func apply(_ event: CGEvent) {
        guard event.type == .keyDown else { return }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if code == 36 { text += "⏎"; return }
        guard !event.flags.contains(.maskCommand) else { return }
        if code == 51 { if !text.isEmpty { text.removeLast() }; return }
        if code == 49 { text += " "; return }
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
        text += String(utf16CodeUnits: chars, count: length)
    }
}

/// The test's own "current layout". The test never changes the system input source:
/// that would switch the layout under the user's fingers while the test runs.
enum FakeInput {
    nonisolated(unsafe) static var currentID: String?
}
