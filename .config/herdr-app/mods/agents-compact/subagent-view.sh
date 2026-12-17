#!/bin/bash

# Follows one running `Claude Code` subagent's own transcript, opened from its
# row in the `agents-compact` mod of the `Herdr` app, which has no terminal of
# its own to show. `Claude Code` writes it beside the session transcript, at
# `<session>/subagents/agent-<agent ID>.jsonl`, with a `.meta.json` that names
# the `Agent` tool use that started it and says when it finished, so a
# foreground row, known only by its tool use ID, finds its transcript too.
# Prints the task, the subagent's text and each tool call on one line, stops
# following when the subagent finishes, its transcript stops growing, or on
# `q`, then waits for a key, at most 5 minutes.
# Usage: subagent-view.sh <session transcript> <call|subagent> <ID>

set -e

# How long a transcript may stay the same before the view stops, overridden by
# the tests.
IDLE_SECONDS=${SUBAGENT_VIEW_IDLE_SECONDS:-600}
[[ $IDLE_SECONDS =~ ^[0-9]{1,6}$ ]] || IDLE_SECONDS=600

transcript=$1
kind=$2
id=$3

# The ID becomes part of a path, so only the characters the hook accepts.
if [[ ! $transcript =~ ^/.*\.jsonl$ || ! $id =~ ^[A-Za-z0-9_-]{1,64}$ ]] || [[ $kind != call && $kind != subagent ]]; then
  echo "Usage: subagent-view.sh <session transcript> <call|subagent> <ID>" >&2
  exit 1
fi

directory="${transcript%.jsonl}/subagents"

# The subagent's transcript, empty until `Claude Code` writes it.
find_transcript() {
  local meta
  if [ "$kind" = subagent ]; then
    [ -f "$directory/agent-$id.jsonl" ] && echo "$directory/agent-$id.jsonl"
    return 0
  fi
  for meta in "$directory"/agent-*.meta.json; do
    [ -f "$meta" ] || continue
    if jq -e --arg id "$id" '.toolUseId == $id' "$meta" >/dev/null 2>&1; then
      echo "${meta%.meta.json}.jsonl"
      return 0
    fi
  done
}

# A subagent starts writing a moment after its row appears.
file=""
for _ in $(seq 1 30); do
  file=$(find_transcript)
  [ -n "$file" ] && [ -f "$file" ] && break
  sleep 1
done
if [ -z "$file" ] || [ ! -f "$file" ]; then
  echo "No transcript found for this subagent in $directory."
  read -rsn1 -t 300 -p "Press any key to close." || true
  exit 0
fi
meta="${file%.jsonl}.meta.json"

# The transcript holds text from the web and from tools, so control characters
# other than a newline are dropped before they reach the terminal.
filter='
  def clean: gsub("[\u0000-\u0009\u000b-\u001f\u007f-\u009f]"; " ");
  def short: tostring | clean | gsub("\n"; " ") | .[0:160];
  # A reminder Claude Code adds is a user message too, it starts with a tag.
  if .type == "user" and (.message.content | type) == "string" and (.message.content | startswith("<") | not) then
    "Task: " + (.message.content | short) + "\n"
  elif .type == "assistant" then
    .message.content[]?
    | if .type == "text" then (.text | clean) + "\n"
      elif .type == "tool_use" then
        "> " + .name + " " + (.input | (.description // .command // .file_path // .pattern // .url // .message // .prompt // .) | short)
      else empty end
  else empty end'

tail -n +1 -F "$file" 2>/dev/null > >(jq --unbuffered -r "$filter" 2>/dev/null) &
follower=$!

# A subagent stopped with Esc or by a session end may never mark itself
# finished, so a transcript that stops growing ends the view too, and every
# wait has a timeout, so no view outlives its subagent for long.
size=-1
changed=$SECONDS
reason=""
while true; do
  if jq -e '.finished == true' "$meta" >/dev/null 2>&1; then
    # Lets the last lines through before the follower stops.
    sleep 1
    reason="Subagent finished."
    break
  fi
  now_size=$(wc -c <"$file" 2>/dev/null || echo 0)
  if [ "$now_size" != "$size" ]; then
    size=$now_size
    changed=$SECONDS
  elif ((SECONDS - changed > IDLE_SECONDS)); then
    reason="No new lines for $((IDLE_SECONDS / 60)) minutes, stopped following."
    break
  fi
  # A status over 128 is the timeout, anything else under it is a closed input.
  if read -rsn1 -t 2 key; then
    [ "$key" = q ] && break
  elif [ $? -le 128 ]; then
    sleep 2
  fi
done
kill "$follower" 2>/dev/null || true

if [ -n "$reason" ]; then
  echo
  echo "$reason"
fi
read -rsn1 -t 300 -p "Press any key to close." || true
