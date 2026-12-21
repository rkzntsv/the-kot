#!/bin/zsh
# Publishes a new version on GitHub: runs the tests, bumps VERSION, installs locally, commits, tags,
# pushes and creates a release with the-kot.zip. Installed apps pick it up on their next check.
# Usage: ./release.sh                     — next version (1.0.0 → 1.0.1)
#        ./release.sh 1.1.0 "Что нового"  — given version and release notes
#        SKIP_INSTALL=1 ./release.sh      — publish without installing here (to test the in-app update)
set -euo pipefail
cd "$(dirname "$0")"

GH=$(command -v gh || echo "$HOME/.local/bin/gh")
REPO=$(tr -d '[:space:]' < UPDATE_REPOSITORY)
if ! "$GH" auth status >/dev/null 2>&1; then
    echo "Сначала войди в GitHub: $GH auth login --web --git-protocol https"
    exit 1
fi

current=$(tr -d '[:space:]' < VERSION)
if [[ -n "${1:-}" ]]; then
    version=$1
elif ! git rev-parse -q --verify "refs/tags/v$current" >/dev/null 2>&1; then
    version=$current                      # not released yet
else
    parts=(${(s:.:)current})
    parts[-1]=$((parts[-1] + 1))
    version=${(j:.:)parts}
fi
# Everything after "---" is for the GitHub page only; the app shows just the part above it.
notes="${2:-Версия $version}

---
**Уже установлено?** Нажмите на EN/RU справа вверху → «О программе» → «Установить».
**Устанавливаете впервые?** Пошаговая инструкция: https://github.com/$REPO#как-установить"

echo "== Tests"
Tests/run-flow.sh 2>&1 | tail -1
Tests/run-detector.sh 2>&1 | tail -1

echo "== Build $version"
echo "$version" > VERSION
if [[ -n "${SKIP_INSTALL:-}" ]]; then ./build-app.sh; else ./install.sh; fi
rm -f build/the-kot.zip
ditto -c -k --keepParent "build/the kot.app" build/the-kot.zip

echo "== Publish to github.com/$REPO"
if [[ ! -d .git ]]; then
    git init -q -b main
    # Personal repository: commit as the GitHub account, not with the work e-mail.
    git config user.name "Roman Kuznetsov"
    git config user.email "99118967+rkzntsv@users.noreply.github.com"
fi
"$GH" auth setup-git
git add -A
git commit -q -m "Release $version" || true
git tag -f "v$version"
if ! "$GH" repo view "$REPO" >/dev/null 2>&1; then
    "$GH" repo create "$REPO" --public --source . --remote origin \
        --description "Auto-fixes text typed in the wrong RU/EN keyboard layout on macOS"
fi
git push -q -u origin main
git push -q -f origin "v$version"
"$GH" release create "v$version" build/the-kot.zip --repo "$REPO" \
    --title "the kot $version" --notes "$notes"
echo "Released $version: https://github.com/$REPO/releases/tag/v$version"
