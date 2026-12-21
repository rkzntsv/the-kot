#!/bin/zsh
# Checks the language detector on word lists. Needs the "ABC" and "Russian" layouts installed; never switches them.
set -e
cd "${0:A:h}/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cp Sources/TheKot/{KeyboardLayouts,LanguageDetector,Settings,CommonWords}.swift Tests/detector/main.swift "$build/"
if grep -q "TISSelectInputSource" "$build/main.swift"; then echo "The test must not switch layouts." >&2; exit 1; fi
swiftc -O -swift-version 5 -o "$build/detector" "$build"/*.swift
"$build/detector"
