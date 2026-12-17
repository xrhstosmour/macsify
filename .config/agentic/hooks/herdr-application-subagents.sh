#!/bin/bash

# Shows each running `Claude Code` subagent as a child row in the `Herdr` app's
# agents list. A subagent is not a terminal, so each one is a label on its
# parent's terminal, one label for each subagent so hooks that fire together
# never race on a shared value. `agents.call.<tool use ID>` is a launch seen
# before `Claude Code` knows the subagent's ID, `agents.subagent.<agent ID>` is a
# running one, `.config/herdr-app/mods/agents-compact/main.js` draws both.
# A call label is replaced by a subagent label when a background launch returns,
# and dropped when a foreground subagent completes or fails, so a stopped one
# leaves no row. Does nothing outside an app terminal, which is where
# `HC_TERMINAL_ID` is set. A `PreToolUse` hook that exits 2 blocks the `Agent`
# call, so every path ends in exit 0.
# Usage: the hook payload on standard input, the event is read from it.

[ -n "${HC_TERMINAL_ID:-}" ] || exit 0

payload=$(cat)

field() {
  jq -r "$1 // empty" <<<"$payload" 2>/dev/null
}

# The ID becomes part of a label key, so only plain characters are accepted.
valid() {
  [[ $1 =~ ^[A-Za-z0-9_-]{1,64}$ ]]
}

label() {
  hc label "$HC_TERMINAL_ID" "$@" >/dev/null 2>&1
}

# The row's type, description, start time and the session's transcript, where
# `subagent-view.sh` of the `agents-compact` mod finds the subagent's own
# transcript when the row is clicked. The description is free text from the model, so control
# characters are dropped and it is cut to 80. A transcript that is not an
# absolute `.jsonl` path is left out, the row then shows its parent.
entry() {
  jq -c --argjson since "$(date +%s)" '{
    type: (.tool_input.subagent_type // "general-purpose"),
    description: ((.tool_input.description // "") | gsub("[[:cntrl:]]"; " ") | .[0:80]),
    since: $since
  } + (.transcript_path
    | if type == "string" and test("^/[^[:cntrl:]]*\\.jsonl$") then {transcript: .} else {} end)' <<<"$payload" 2>/dev/null
}

# The terminal's label keys that match the pattern, one per line. Other labels,
# such as `agents.hold` and `resume.record`, never match.
keys() {
  hc get "$HC_TERMINAL_ID" --json 2>/dev/null |
    jq -r '.labels // {} | keys[]' 2>/dev/null |
    grep -E "$1"
}

# Removes the label keys read one per line from standard input, in one call.
remove() {
  local removals=() key
  while IFS= read -r key; do
    [ -n "$key" ] && removals+=("$key=")
  done
  [ "${#removals[@]}" -eq 0 ] || label "${removals[@]}"
}

# Keeps the call keys whose `Agent` call already has a result in the
# transcript, one stopped with Esc. A prompt typed during a turn can fire
# `UserPromptSubmit` while a foreground subagent still runs, its call has no
# result yet, so its row stays.
answered() {
  local transcript key
  transcript=$(field .transcript_path)
  [ -f "$transcript" ] || return 0
  while IFS= read -r key; do
    grep -qF "\"tool_use_id\":\"${key#agents.call.}\"" "$transcript" && echo "$key"
  done
}

# Keeps the subagent keys of background agents missing from the running tasks
# that `Stop` lists, one stopped from the tasks panel can end without a
# `SubagentStop`. Without the list it keeps none.
stopped() {
  local running
  running=$(jq -c 'if (.background_tasks | type) == "array"
    then [.background_tasks[].id?] else empty end' <<<"$payload" 2>/dev/null)
  [ -n "$running" ] || return 0
  jq -Rr --argjson running "$running" \
    'select(ltrimstr("agents.subagent.") as $id | $running | any(. == $id) | not)'
}

case "$(field .hook_event_name)" in
  PreToolUse)
    call=$(field .tool_use_id)
    value=$(entry)
    # An empty value would read as a removal.
    if valid "$call" && [ -n "$value" ]; then
      label "agents.call.$call=$value"
    fi
    ;;
  PostToolUse)
    if [ "$(field .tool_name)" = TaskStop ]; then
      # A background agent's task ID is its agent ID.
      agent=$(field '.tool_response.task_id? // .tool_input.task_id // .tool_input.shell_id')
      if valid "$agent"; then
        label "agents.subagent.$agent="
      fi
      exit 0
    fi
    call=$(field .tool_use_id)
    agent=$(field .tool_response.agentId)
    valid "$call" || exit 0
    value=$(entry)
    status=$(field .tool_response.status)
    if [ "$status" = async_launched ] && valid "$agent" && [ -n "$value" ]; then
      label "agents.call.$call=" "agents.subagent.$agent=$value"
    else
      label "agents.call.$call="
    fi
    ;;
  PostToolUseFailure)
    call=$(field .tool_use_id)
    if valid "$call"; then
      label "agents.call.$call="
    fi
    ;;
  SubagentStop)
    agent=$(field .agent_id)
    if valid "$agent"; then
      label "agents.subagent.$agent="
    fi
    ;;
  UserPromptSubmit)
    keys '^agents\.call\.' | answered | remove
    ;;
  Stop)
    # A turn that ends has no call left running.
    { keys '^agents\.call\.'; keys '^agents\.subagent\.' | stopped; } | remove
    ;;
  SessionStart)
    # A compaction continues the same session, its subagents still run.
    [ "$(field .source)" = compact ] || keys '^agents\.(call|subagent)\.' | remove
    ;;
  SessionEnd)
    keys '^agents\.(call|subagent)\.' | remove
    ;;
esac
exit 0
