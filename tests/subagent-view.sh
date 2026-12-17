#!/bin/bash

# Checks `.config/herdr-app/mods/agents-compact/subagent-view.sh`: it finds a
# subagent's transcript by agent ID and by the tool use ID in its `meta.json`,
# prints the task, text and tool calls but not a reminder, drops terminal
# control characters, stops on a finished subagent and on one whose transcript
# stopped growing, and rejects a relative transcript path, an ID with other
# characters and an unknown kind before reading anything.

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VIEW="$TESTS_SCRIPT_DIRECTORY/../.config/herdr-app/mods/agents-compact/subagent-view.sh"

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT
failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

session="$TEST_DIRECTORY/session.jsonl"
subagents="$TEST_DIRECTORY/session/subagents"
mkdir -p "$subagents"
touch "$session"
{
  echo '{"type":"user","message":{"role":"user","content":"Check the docs"}}'
  echo '{"type":"user","message":{"role":"user","content":"<system-reminder>hidden</system-reminder>"}}'
  jq -nc --arg text $'Found it \e[31mred\e[0m and \u009b2Jcleared' \
    '{type: "assistant", message: {content: [{type: "text", text: $text}]}}'
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"ls","description":"List files"}}]}}'
} >"$subagents/agent-a1.jsonl"
echo '{"toolUseId":"toolu_01","finished":true}' >"$subagents/agent-a1.meta.json"

# Usage: view <arguments...>, with no keyboard, so every wait ends on its own.
view() {
  bash "$VIEW" "$@" </dev/null 2>&1
}

by_agent=$(view "$session" subagent a1)
by_call=$(view "$session" call toolu_01)

grep -qF "Task: Check the docs" <<<"$by_agent" || fail "the task was not printed"
grep -qF "hidden" <<<"$by_agent" && fail "a reminder was printed"
grep -qF "Found it" <<<"$by_agent" || fail "the subagent's text was not printed"
grep -qF "> Bash List files" <<<"$by_agent" || fail "a tool call was not printed on one line"
grep -qF "Subagent finished." <<<"$by_agent" || fail "a finished subagent was not reported"
LC_ALL=C grep -q $'\e' <<<"$by_agent" && fail "an escape character reached the terminal"
# U+009B as UTF-8 bytes, so the check does not depend on the locale.
LC_ALL=C grep -q $'\xc2\x9b' <<<"$by_agent" && fail "an 8-bit control sequence reached the terminal"
grep -qF "> Bash List files" <<<"$by_call" || fail "the tool use ID did not find the transcript through meta.json"

# A subagent that never marks itself finished ends the view once its transcript stops growing.
cp "$subagents/agent-a1.jsonl" "$subagents/agent-a2.jsonl"
echo '{"toolUseId":"toolu_02"}' >"$subagents/agent-a2.meta.json"
stalled=$(SUBAGENT_VIEW_IDLE_SECONDS=1 view "$session" subagent a2)
grep -qF "stopped following" <<<"$stalled" || fail "a transcript that stopped growing kept the view open"

view relative/session.jsonl subagent a1 >/dev/null && fail "a relative transcript path was accepted"
view "$session" subagent "../a1" >/dev/null && fail "an ID with other characters was accepted"
view "$session" other a1 >/dev/null && fail "an unknown kind was accepted"

[ "$failures" = "0" ] && echo "subagent-view: all checks passed"
exit "$failures"
