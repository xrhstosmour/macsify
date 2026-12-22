#!/bin/bash

# Checks what `statusline.sh` prints for a session: every segment at full
# width, the order segments drop in on a narrow terminal, the time left shown
# only from 65%, a `/rename` title over the slug, and nothing broken when
# Claude Code sends no fields. Compares the text with the colors stripped.

set -e

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STATUSLINE_SCRIPT="$TESTS_SCRIPT_DIRECTORY/../.config/agentic/hooks/statusline.sh"

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

# The script caches each session's title in `TMPDIR`, kept inside the test.
export TMPDIR="$TEST_DIRECTORY"

failures=0

git init -q -b fix/review-findings "$TEST_DIRECTORY/repository"
printf '%s\n' '{"type":"user","slug":"quiet-river"}' '{"type":"custom-title","customTitle":"review-session"}' >"$TEST_DIRECTORY/titled.jsonl"
printf '%s\n' '{"type":"user","slug":"quiet-river"}' >"$TEST_DIRECTORY/untitled.jsonl"

# Usage:
#   payload <transcript> <5h percent> <7d percent>
payload() {
  local now
  now=$(date +%s)
  jq -n --arg directory "$TEST_DIRECTORY/repository" --arg transcript "$1" \
    --argjson five_hour "$2" --argjson seven_day "$3" \
    --argjson five_hour_reset $((now + 3 * 3600 + 9 * 60 + 30)) --argjson seven_day_reset $((now + 4 * 86400 + 11 * 3600 + 30)) \
    '{workspace: {current_dir: $directory}, transcript_path: $transcript, model: {display_name: "Opus 5.5"}, effort: {level: "high"},
      context_window: {used_percentage: 15.4},
      rate_limits: {five_hour: {used_percentage: $five_hour, resets_at: $five_hour_reset}, seven_day: {used_percentage: $seven_day, resets_at: $seven_day_reset}}}'
}

# Usage:
#   expect <columns> <payload> <expected text> <message>
expect() {
  local actual
  actual=$(COLUMNS=$1 bash "$STATUSLINE_SCRIPT" <<<"$2" | sed $'s/\033\\[[0-9;]*m//g')
  if [ "$actual" != "$3" ]; then
    echo "FAIL: $4"
    echo "  expected: $3"
    echo "  actual:   $actual"
    failures=$((failures + 1))
  fi
}

expect 124 "$(payload "$TEST_DIRECTORY/titled.jsonl" 68 10)" \
  "fix/review-findings │ review-session │ Opus high │ ctx 15% │ 5h: 68% (3h 9m) │ 7d: 10%" \
  "a wide terminal did not show every segment, or showed the 7d reset below 65%"

expect 124 "$(payload "$TEST_DIRECTORY/titled.jsonl" 40 80)" \
  "fix/review-findings │ review-session │ Opus high │ ctx 15% │ 5h: 40% │ 7d: 80% (4d 11h)" \
  "the time left did not follow each limit's own percentage"

expect 70 "$(payload "$TEST_DIRECTORY/titled.jsonl" 68 10)" \
  "fix/review-findings │ review-session │ ctx 15% │ 5h: 68% (3h 9m)" \
  "a narrow terminal did not drop 7d and then the model"

expect 54 "$(payload "$TEST_DIRECTORY/titled.jsonl" 68 10)" \
  "fix/review-findings │ ctx 15% │ 5h: 68% (3h 9m)" \
  "a very narrow terminal did not also drop the session name"

expect 124 "$(payload "$TEST_DIRECTORY/untitled.jsonl" 68 10)" \
  "fix/review-findings │ quiet-river │ Opus high │ ctx 15% │ 5h: 68% (3h 9m) │ 7d: 10%" \
  "a session with no title did not fall back to its slug"

# The cached title must follow a later `/rename`, and a control character in
# it must not reach the terminal.
printf '%s\n' '{"type":"custom-title","customTitle":"renamed\u001b]0;x\u0007"}' >>"$TEST_DIRECTORY/titled.jsonl"
expect 124 "$(payload "$TEST_DIRECTORY/titled.jsonl" 68 10)" \
  "fix/review-findings │ renamed]0;x │ Opus high │ ctx 15% │ 5h: 68% (3h 9m) │ 7d: 10%" \
  "a cached title did not follow a later rename, or kept its control characters"

# Without a UTF-8 locale a Greek title is still cut and measured by character.
printf '%s\n' '{"type":"custom-title","customTitle":"αβγδεζηθικλμνξοπρστυφχψωαβγδεζηθικλμνξοπρστ"}' >"$TEST_DIRECTORY/greek.jsonl"
LC_ALL=C expect 124 "$(payload "$TEST_DIRECTORY/greek.jsonl" 68 10)" \
  "fix/review-findings │ αβγδεζηθικλμνξοπρστυφχψωαβγδεζηθικλμνξο… │ Opus high │ ctx 15% │ 5h: 68% (3h 9m) │ 7d: 10%" \
  "a Greek title under the C locale was cut or measured by byte"

# Each compaction is counted once, also across the cached rescans.
printf '%s\n' '{"type":"user","slug":"quiet-river"}' '{"type":"system","subtype":"compact_boundary"}' >"$TEST_DIRECTORY/compacted.jsonl"
expect 124 "$(payload "$TEST_DIRECTORY/compacted.jsonl" 10 10)" \
  "fix/review-findings │ quiet-river │ Opus high │ ctx 15% 1x compacted │ 5h: 10% │ 7d: 10%" \
  "a compaction was not counted"
printf '%s\n' '{"type":"system","subtype":"compact_boundary"}' >>"$TEST_DIRECTORY/compacted.jsonl"
expect 124 "$(payload "$TEST_DIRECTORY/compacted.jsonl" 10 10)" \
  "fix/review-findings │ quiet-river │ Opus high │ ctx 15% 2x compacted │ 5h: 10% │ 7d: 10%" \
  "a later compaction was missed or an earlier one counted twice"

# A compaction line caught half written is counted once it is whole.
printf '%s\n%s' '{"type":"user","slug":"quiet-river"}' '{"type":"system","subtype":"comp' >"$TEST_DIRECTORY/partial.jsonl"
expect 124 "$(payload "$TEST_DIRECTORY/partial.jsonl" 10 10)" \
  "fix/review-findings │ Opus high │ ctx 15% │ 5h: 10% │ 7d: 10%" \
  "a half written line was scanned"
printf '%s\n' 'act_boundary"}' >>"$TEST_DIRECTORY/partial.jsonl"
expect 124 "$(payload "$TEST_DIRECTORY/partial.jsonl" 10 10)" \
  "fix/review-findings │ quiet-river │ Opus high │ ctx 15% 1x compacted │ 5h: 10% │ 7d: 10%" \
  "a compaction cut in half by a refresh was missed"

# A cached count with a leading zero is rebuilt, not read as octal.
printf '1\x1f\x1f\x1f08\n' >"$TMPDIR/agentic-statusline-compacted"
expect 124 "$(payload "$TEST_DIRECTORY/compacted.jsonl" 10 10)" \
  "fix/review-findings │ quiet-river │ Opus high │ ctx 15% 2x compacted │ 5h: 10% │ 7d: 10%" \
  "a cached count with a leading zero broke the status line"

expect 124 '{}' "" "an empty payload printed something or failed"

if [ "$failures" -gt 0 ]; then
  echo "$failures statusline check(s) failed."
  exit 1
fi
echo "statusline checks passed."
