#!/bin/bash

# Checks what the `improve-ai-setup` usage scan counts in made-up transcripts:
# a repeated turn once, nothing older than the window, a short reply by what it
# unblocked, a subagent's server call, the replay, and no transcript text.

set -e

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
USAGE_SCAN_SCRIPT="$TESTS_SCRIPT_DIRECTORY/../.config/agentic/skills/improve-ai-setup/scripts/usage_scan.py"

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT
PROJECT_DIRECTORY="$TEST_DIRECTORY/projects/example"
mkdir -p "$PROJECT_DIRECTORY/compacted/subagents"

failures=0

# Read once, a clock read for each record shifts the waits by a second when the
# run crosses one.
NOW=$(date +%s)

# Usage:
#   turn <record id> <message id> <seconds ago> <context tokens> <content blocks>
turn() {
  jq -nc --argjson now "$NOW" --arg id "$1" --arg message "$2" --argjson ago "$3" --argjson context "$4" --argjson content "$5" \
    '{type: "assistant", uuid: $id, timestamp: ($now - $ago | todate),
      message: {id: $message, model: "example", content: $content, usage: {cache_read_input_tokens: $context, output_tokens: 10}}}'
}

# Usage:
#   prompt <record id> <seconds ago> <content>
prompt() {
  jq -nc --argjson now "$NOW" --arg id "$1" --argjson ago "$2" --argjson content "$3" \
    '{type: "user", uuid: $id, timestamp: ($now - $ago | todate), message: {content: $content}}'
}

# Usage:
#   expect <line of the report> <message>
expect() {
  if ! grep -qxF -- "$1" <<<"$report"; then
    echo "FAIL: $2"
    echo "  expected: $1"
    failures=$((failures + 1))
  fi
}

QUESTION='[{"type": "text", "text": "PRIVATE-ANSWER Shall I commit and push?"}]'
UNREAD_EDIT='[{"type": "tool_result", "is_error": true, "content": "File has not been read yet."}]'
SERVER_CALL='[{"type": "tool_use", "name": "mcp__called__read", "input": {}}]'

# One answer written as two records, a short reply, a compaction, and a turn from
# before the window.
{
  turn old-turn old-message $((40 * 86400)) 900000 "$QUESTION"
  turn first-record first-message 600 100000 '[]'
  turn second-record first-message 600 100000 "$QUESTION"
  prompt approval 480 '"yes please"'
  jq -nc --argjson now "$NOW" '{type: "system", subtype: "compact_boundary", uuid: "compaction", timestamp: ($now - 400 | todate), compactMetadata: {preTokens: 167000}}'
  jq -nc --argjson now "$NOW" '{type: "attachment", uuid: "servers", timestamp: ($now - 390 | todate), attachment: {addedNames: ["mcp__called__read", "mcp__unused__read"]}}'
  turn third-record third-message 300 120000 '[]'
  prompt unread-edit 290 "$UNREAD_EDIT"
  prompt proof 280 '"PRIVATE-PROMPT are you sure it works?"'
} >"$PROJECT_DIRECTORY/compacted.jsonl"
turn subagent-record subagent-message 350 50000 "$SERVER_CALL" >"$PROJECT_DIRECTORY/compacted/subagents/agent.jsonl"

# A resumed session starts with a copy of the older records.
{
  cat "$PROJECT_DIRECTORY/compacted.jsonl"
  turn growth-1 growth-message-1 200 100000 '[]'
  turn growth-2 growth-message-2 190 140000 '[]'
  turn growth-3 growth-message-3 180 180000 '[]'
} >"$PROJECT_DIRECTORY/resumed.jsonl"

report=$(python3 "$USAGE_SCAN_SCRIPT" --projects "$TEST_DIRECTORY/projects" --windows 200000,400000)

expect "Last 30 days: 2 sessions, 5 turns, 1 subagent turns" "a turn was repeated, lost or taken from before the window"
expect "  compactions: 1" "the compaction was not counted once"
expect "  tokens when one starts and on the turn after it, medians: 167,000 and 120,000" "the sizes around the compaction are wrong"
expect "  edits refused as not read: 1, after a compaction: 1" "the refused edit was not tied to the compaction"
expect "Short replies that only unblocked work: 1, median wait 120 seconds" "the short reply or its wait is wrong"
expect "  commit, push, PR or merge approval: 1" "the short reply was not grouped by what it unblocked"
expect "Prompts asking for proof: 1" "the prompt asking for proof was not counted"
expect "  called: 1 sessions, 1 calls" "the server call of a subagent was not counted"
expect "  unused: 1 sessions, 0 calls" "a server without calls was not listed"

for window in "200,000:1" "400,000:0"; do
  if ! grep -qE "^  ${window%:*}: [0-9,]+ per turn, ${window#*:} compactions$" <<<"$report"; then
    echo "FAIL: the replay at ${window%:*} does not compact ${window#*:} times"
    failures=$((failures + 1))
  fi
done

if grep -q "PRIVATE" <<<"$report"; then
  echo "FAIL: the report prints transcript text"
  failures=$((failures + 1))
fi

if [ "$failures" -gt 0 ]; then
  echo "$report"
  echo "usage-scan: $failures failed"
  exit 1
fi

echo "usage-scan: all checks passed"
