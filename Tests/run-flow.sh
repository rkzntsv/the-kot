#!/bin/zsh
# Runs Tests/flow against the app sources. Needs the "ABC" and "Russian" layouts to be installed.
# The current layout is simulated: the system layout is never switched, so it is safe to type while the test runs.
set -e
cd "${0:A:h}/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

cp Sources/TheKot/{KeyboardMonitor,KeyboardLayouts,LanguageDetector,Settings,CommonWords,DebugLog}.swift Tests/flow/*.swift "$build/"
# Drive the monitor directly: no event tap, no excluded apps, posted events go to the fake screen.
sed -i '' \
    -e 's/    private func handle(type/    func handle(type/' \
    -e 's/return settings.isExcluded(id)/_ = id; return false/' \
    -e 's/event.post(tap: .cghidEventTap)/Screen.apply(event)/' \
    -e 's/times > 0 \&\& focusedFieldHasSelection() ? 1 : 0/0/' \
    -e 's/completion == 0, selectBeforeCursorInSpotlight(times)/false/' \
    "$build/KeyboardMonitor.swift"
# Simulated layout instead of the system one.
sed -i '' \
    -e 's/        TISSelectInputSource(source)/        FakeInput.currentID = id/' \
    -e 's/        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()/        guard let id = FakeInput.currentID else { return nil }/' \
    -e '/guard let id = KeyboardLayout(source: source)?.id else { return nil }/d' \
    "$build/KeyboardLayouts.swift"
if grep -q "TISSelectInputSource\|TISCopyCurrentKeyboard" "$build"/*.swift; then
    echo "The test would switch the system layout; fix the sed patterns above." >&2
    exit 1
fi

swiftc -swift-version 5 -o "$build/flow" "$build"/*.swift
"$build/flow"
