#!/bin/bash

# Fails on an em dash in the prose of `.config/agentic` Markdown, `communication.md`
# bans it and it kept coming back. Fenced blocks and inline code spans are skipped,
# so a rule or a template can still name the character.

set -eo pipefail

exit_status=0

# Captured instead of read through process substitution, whose failure `set -e`
# misses, so a failed `find` or an empty list fails the check instead of passing it.
markdown_files=$(find .config/agentic -name '*.md' | sort)

if [ -z "$markdown_files" ]; then
    echo "::error::No Markdown files found under .config/agentic"
    exit 1
fi

while IFS= read -r markdown_file; do
    # A fence closes only on the marker that opened it, so a `~~~` line inside a
    # ``` block does not end the block early.
    line_numbers=$(awk '
        /^[[:space:]]*(```|~~~)/ {
            marker = $0
            sub(/^[[:space:]]*/, "", marker)
            marker = substr(marker, 1, 3)
            if (fence == "") { fence = marker; next }
            if (marker == fence) { fence = ""; next }
        }
        fence != "" { next }
        {
            prose = $0
            gsub(/`[^`]*`/, "", prose)
            if (index(prose, "—") > 0) print NR
        }
    ' "$markdown_file")

    for line_number in $line_numbers; do
        echo "::error file=${markdown_file},line=${line_number}::Em dash in prose, use a comma"
        exit_status=1
    done
done <<< "$markdown_files"

exit "$exit_status"
