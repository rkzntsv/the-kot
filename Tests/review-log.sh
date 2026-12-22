#!/bin/zsh
# Shows the likely mistakes ("⚑") from the debug log, each with the decisions that led to it.
# Each one also comes with the sentence around it from TheKot.flags.log, the word in question in brackets.
# Usage: Tests/review-log.sh [since]   e.g. Tests/review-log.sh "2026-12-20 14:00"
log=${THEKOT_LOG:-~/Library/Logs/TheKot.log}
flags=${log%.log}.flags.log
[[ -f $log ]] || { echo "No log: enable it with 'defaults write local.layoutswitcher debugLog -bool true' and restart the app."; exit 1; }
since=${1:-}

awk -v since="$since" -v flags="$flags" '
    BEGIN {
        # Flag line → the sentence around it.
        while ((getline line < flags) > 0) {
            if (line ~ /⚑/) last = line
            else if (last != "") { sentence[last] = line; last = "" }
        }
    }
    since != "" && substr($0, 1, length(since)) < since { next }
    / key [0-9]+ flags=/ { next }            # raw key presses: too noisy for a review
    /⚑/ {
        count++
        print "──────── #" count
        for (i = 0; i < n; i++) print "   " context[(start + i) % 6]
        print ">> " $0
        if ($0 in sentence) print "   текст:" sentence[$0]
        n = 0; start = 0
        next
    }
    { context[(start + n) % 6] = $0; if (n < 6) n++; else start = (start + 1) % 6 }
    END { print (count ? count : 0) " flagged moment(s)" }
' "$log"
