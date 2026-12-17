#!/bin/bash

# Checks `.config/agentic/hooks/herdr-application-subagents.sh`: outside an app
# terminal it writes nothing, a launch adds a call label that its return or
# failure removes, a background launch turns it into a subagent label that
# `SubagentStop` or `TaskStop` removes, a prompt clears only answered calls, a
# stop clears every call and the subagents its running tasks miss, a session
# end clears both, a compaction clears neither, an ID with other characters
# writes nothing, a long description with control characters is cleaned and
# cut, a label records the session transcript only as an absolute `.jsonl`
# path, and no sweep touches `agents.hold` or `resume.record`. `hc` is a stub
# that keeps the terminal's labels in a file as a `JSON` object.

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$TESTS_SCRIPT_DIRECTORY/../.config/agentic/hooks/herdr-application-subagents.sh"

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

mkdir -p "$TEST_DIRECTORY/bin"
cat >"$TEST_DIRECTORY/bin/hc" <<'STUB'
#!/bin/bash
labels="$HC_STUB_DIRECTORY/labels"
[ -f "$labels" ] || echo '{}' >"$labels"
[ -z "${HC_STUB_FAIL:-}" ] || exit 1
case "$1" in
  label)
    shift 2
    for pair in "$@"; do
      key="${pair%%=*}"
      value="${pair#*=}"
      if [ -n "$value" ]; then
        jq -c --arg key "$key" --arg value "$value" '.[$key] = $value' "$labels" >"$labels.next"
      else
        jq -c --arg key "$key" 'del(.[$key])' "$labels" >"$labels.next"
      fi
      mv "$labels.next" "$labels"
    done
    ;;
  get)
    jq -c '{labels: .}' "$labels"
    ;;
esac
STUB
chmod +x "$TEST_DIRECTORY/bin/hc"
export PATH="$TEST_DIRECTORY/bin:$PATH"
export HC_STUB_DIRECTORY="$TEST_DIRECTORY"
failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

reset() {
  echo '{"agents.hold":"1","resume.record":"{}"}' >"$TEST_DIRECTORY/labels"
}

# Usage: fire <payload>
fire() {
  printf '%s' "$1" | bash "$HOOK"
}

# Usage: has <key> <jq expression on the value>
has() {
  jq -e --arg key "$1" "(.[\$key] // empty) | $2" "$TEST_DIRECTORY/labels" >/dev/null 2>&1
}

gone() {
  jq -e --arg key "$1" 'has($key) | not' "$TEST_DIRECTORY/labels" >/dev/null
}

keeps_others() {
  jq -e 'has("agents.hold") and has("resume.record")' "$TEST_DIRECTORY/labels" >/dev/null
}

launch='{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_use_id":"toolu_01ABc-x","tool_input":{"description":"Check the docs","subagent_type":"Explore"}}'

reset
unset HC_TERMINAL_ID
fire "$launch"
[ "$(jq -c . "$TEST_DIRECTORY/labels")" = '{"agents.hold":"1","resume.record":"{}"}' ] || fail "wrote a label outside an app terminal"

export HC_TERMINAL_ID="t1f"
fire "$launch"
has agents.call.toolu_01ABc-x 'fromjson | .type == "Explore" and .description == "Check the docs" and (.since | type == "number")' || fail "a launch did not add its call label"

reset
fire '{"hook_event_name":"PreToolUse","tool_use_id":"toolu_02","tool_input":{"description":"Plain"}}'
has agents.call.toolu_02 'fromjson | .type == "general-purpose"' || fail "a launch without a type did not default it"

reset
long=$(printf 'x%.0s' $(seq 1 120))
jq -nc --arg description "$(printf 'one\ntwo\tthree %s' "$long")" \
  '{hook_event_name: "PreToolUse", tool_use_id: "toolu_03", tool_input: {description: $description}}' |
  bash "$HOOK"
has agents.call.toolu_03 'fromjson | (.description | length == 80 and (test("[[:cntrl:]]") | not) and startswith("one two three x"))' || fail "a long description with control characters was not cleaned and cut"

# The session transcript goes into both labels, so a click finds the
# subagent's own transcript, a path that is not an absolute `.jsonl` is left out.
reset
fire '{"hook_event_name":"PreToolUse","tool_use_id":"toolu_04","transcript_path":"/home/x/session.jsonl","tool_input":{"description":"x"}}'
has agents.call.toolu_04 'fromjson | .transcript == "/home/x/session.jsonl"' || fail "a launch did not record the session transcript"
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_04","transcript_path":"/home/x/session.jsonl","tool_response":{"status":"async_launched","agentId":"a4"},"tool_input":{"description":"x"}}'
has agents.subagent.a4 'fromjson | .transcript == "/home/x/session.jsonl"' || fail "a background launch did not record the session transcript"
fire '{"hook_event_name":"PreToolUse","tool_use_id":"toolu_05","transcript_path":"relative/session.jsonl","tool_input":{"description":"x"}}'
has agents.call.toolu_05 'fromjson | has("transcript") | not' || fail "a relative transcript path was recorded"
fire '{"hook_event_name":"PreToolUse","tool_use_id":"toolu_06","transcript_path":"/home/x/notes.txt","tool_input":{"description":"x"}}'
has agents.call.toolu_06 'fromjson | has("transcript") | not' || fail "a transcript path without .jsonl was recorded"

reset
fire '{"hook_event_name":"PreToolUse","tool_use_id":"bad id=1","tool_input":{"description":"x"}}'
fire '{"hook_event_name":"PreToolUse","tool_use_id":"","tool_input":{"description":"x"}}'
[ "$(jq -c 'keys' "$TEST_DIRECTORY/labels")" = '["agents.hold","resume.record"]' ] || fail "an ID with other characters wrote a label"

reset
fire "$launch"
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_01ABc-x","tool_response":{"status":"completed","agentId":"a1"},"tool_input":{"description":"x"}}'
gone agents.call.toolu_01ABc-x || fail "a completed subagent kept its call label"
gone agents.subagent.a1 || fail "a completed subagent got a subagent label"

reset
fire "$launch"
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_01ABc-x","tool_response":{"status":"async_launched","agentId":"a1"},"tool_input":{"description":"Check the docs","subagent_type":"Explore"}}'
gone agents.call.toolu_01ABc-x || fail "a background launch kept its call label"
has agents.subagent.a1 'fromjson | .type == "Explore" and .description == "Check the docs"' || fail "a background launch did not add its subagent label"

fire '{"hook_event_name":"SubagentStop","agent_id":"a1","agent_type":"Explore"}'
gone agents.subagent.a1 || fail "SubagentStop kept the subagent label"
keeps_others || fail "SubagentStop removed a label that is not a subagent"

reset
fire "$launch"
fire '{"hook_event_name":"PostToolUseFailure","tool_name":"Agent","tool_use_id":"toolu_01ABc-x","error":"Interrupted","is_interrupt":true}'
gone agents.call.toolu_01ABc-x || fail "a failed launch kept its call label"

reset
fire "$launch"
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_09","tool_response":{"status":"async_launched","agentId":"a9"},"tool_input":{"description":"x"}}'
fire '{"hook_event_name":"PostToolUse","tool_name":"TaskStop","tool_use_id":"toolu_10","tool_input":{"task_id":"worker"},"tool_response":{"task_id":"a9","task_type":"local_agent"}}'
gone agents.subagent.a9 || fail "TaskStop kept the stopped subagent label"
has agents.call.toolu_01ABc-x 'type == "string"' || fail "TaskStop removed a call label"

# A prompt clears only a call that has a result in the transcript, one stopped
# with Esc, never one still running while a prompt typed during the turn fires.
reset
transcript="$TEST_DIRECTORY/transcript.jsonl"
echo '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_01ABc-x","is_error":true}]}}' >"$transcript"
fire "$launch"
fire '{"hook_event_name":"PreToolUse","tool_use_id":"toolu_11","tool_input":{"description":"Still running"}}'
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_09","tool_response":{"status":"async_launched","agentId":"a9"},"tool_input":{"description":"x"}}'
fire "{\"hook_event_name\":\"UserPromptSubmit\",\"transcript_path\":\"$transcript\"}"
gone agents.call.toolu_01ABc-x || fail "a prompt left the call label of an answered call"
has agents.call.toolu_11 'type == "string"' || fail "a prompt removed the call label of a running call"
has agents.subagent.a9 'type == "string"' || fail "a prompt removed a running subagent"
fire '{"hook_event_name":"UserPromptSubmit"}'
has agents.call.toolu_11 'type == "string"' || fail "a prompt without a transcript removed a call label"

# A stop ends every call, and removes the subagents missing from its running
# tasks, but only when it lists them.
reset
fire "$launch"
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_09","tool_response":{"status":"async_launched","agentId":"a9"},"tool_input":{"description":"x"}}'
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_08","tool_response":{"status":"async_launched","agentId":"a8"},"tool_input":{"description":"x"}}'
fire '{"hook_event_name":"Stop"}'
gone agents.call.toolu_01ABc-x || fail "Stop left a call label"
has agents.subagent.a9 'type == "string"' || fail "Stop without running tasks removed a subagent"
fire '{"hook_event_name":"Stop","background_tasks":[{"id":"a9","type":"local_agent","status":"running"}]}'
has agents.subagent.a9 'type == "string"' || fail "Stop removed a running subagent"
gone agents.subagent.a8 || fail "Stop kept a subagent missing from its running tasks"
keeps_others || fail "Stop removed a label that is not a subagent"
fire '{"hook_event_name":"Stop","background_tasks":[]}'
gone agents.subagent.a9 || fail "Stop with no running tasks kept a subagent"
keeps_others || fail "Stop with no running tasks removed a label that is not a subagent"

for source in startup resume clear; do
  reset
  fire "$launch"
  fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_09","tool_response":{"status":"async_launched","agentId":"a9"},"tool_input":{"description":"x"}}'
  fire "$launch"
  fire "{\"hook_event_name\":\"SessionStart\",\"source\":\"$source\"}"
  gone agents.call.toolu_01ABc-x || fail "a $source start left a call label"
  gone agents.subagent.a9 || fail "a $source start left a subagent label"
  keeps_others || fail "a $source start removed a label that is not a subagent"
done

reset
fire "$launch"
fire '{"hook_event_name":"PostToolUse","tool_use_id":"toolu_09","tool_response":{"status":"async_launched","agentId":"a9"},"tool_input":{"description":"x"}}'
fire "$launch"
fire '{"hook_event_name":"SessionStart","source":"compact"}'
has agents.call.toolu_01ABc-x 'type == "string"' || fail "a compaction removed a call label"
has agents.subagent.a9 'type == "string"' || fail "a compaction removed a running subagent"

fire '{"hook_event_name":"SessionEnd","reason":"other"}'
gone agents.call.toolu_01ABc-x || fail "a session end left a call label"
gone agents.subagent.a9 || fail "a session end left a subagent label"
keeps_others || fail "a session end removed a label that is not a subagent"

reset
HC_STUB_FAIL=1 fire "$launch" || fail "the hook did not exit 0 when hc failed"
HC_STUB_FAIL=1 fire '{"hook_event_name":"SessionEnd"}' || fail "the hook did not exit 0 on a sweep when hc failed"
fire 'not json' || fail "the hook did not exit 0 on a broken payload"

[ "$failures" = "0" ] && echo "herdr-application-subagents: all checks passed"
exit "$failures"
