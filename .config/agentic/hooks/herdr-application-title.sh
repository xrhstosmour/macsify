#!/bin/bash

# Names a `Claude Code` session in the `Herdr` app after its space, the name the
# person gave it, so the session, its tab and its row in the Agents list read the
# same every time. The space is never renamed, an earlier version renamed it after
# the session title and overwrote names people chose. Runs on `Stop`. Does nothing
# outside an app terminal, where `HC_TERMINAL_ID` is set.
#
# The session title is a `custom-title` transcript line, the format `/rename`
# writes. A `/rename` wins: `LAST_FILE` remembers the title this hook wrote, a
# newer title that is not it came from `/rename` and is kept. Without a record the
# space name is written, a title from before this hook was an automatic one.
# The tab takes the session title while it is automatic, a number, `folder` or
# `folder · Claude Code` from the `tab-names` mod, or the name this hook gave it,
# unless another tab of the space already has that name, a second agent keeps its own.
# Reads the `Stop` hook payload on standard input.

[ -n "${HC_TERMINAL_ID:-}" ] || exit 0

MAX_LENGTH=28
COLORS=("🔴" "🟡" "🟢")
LAST_FILE="${TMPDIR:-/tmp}/herdr-application-session-title-${HC_TERMINAL_ID}"

payload=$(cat)
transcript_path=$(jq -r '.transcript_path // empty' <<<"$payload" 2>/dev/null)
session_id=$(jq -r '.session_id // empty' <<<"$payload" 2>/dev/null)
folder=$(basename "$(jq -r '.cwd // empty' <<<"$payload" 2>/dev/null)")
[ -n "$transcript_path" ] && [ -f "$transcript_path" ] || exit 0

# The other tab names of the space come last, joined by a unit separator.
IFS=$'\t' read -r space_name tab_id tab_name other_tabs < <(
  herdr-app ls 2>/dev/null | jq -r --arg terminal "$HC_TERMINAL_ID" '
    .spaces[] as $space | $space.tabs[] | select(any(.terminals[]; .terminal == $terminal))
    | . as $tab | [$space.name, .id, .name, ([$space.tabs[] | select(.id != $tab.id) | .name] | join("\u001f"))] | @tsv'
)
[ -n "${tab_id:-}" ] && [ -n "${space_name:-}" ] || exit 0

# Usage: strip_color <name>, prints the name without the leading color `herdr_tab_color` adds.
strip_color() {
  local name="$1"
  for candidate in "${COLORS[@]}"; do name="${name#"$candidate "}"; done
  echo "$name"
}

space_name=$(strip_color "$space_name")
bare_tab_name=$(strip_color "$tab_name")
color="${tab_name%"$bare_tab_name"}"

last_title=""
last_tab=""
has_record="false"
if [ -f "$LAST_FILE" ]; then
  has_record="true"
  { IFS= read -r last_title; IFS= read -r last_tab; } <"$LAST_FILE"
fi

current=$(grep '"type":"custom-title"' "$transcript_path" | tail -n 1 | jq -r '.customTitle // empty' 2>/dev/null)
title="$current"
if [ "$has_record" = "false" ] || [ -z "$current" ] || [ "$current" = "$last_title" ]; then
  title="$space_name"
fi

if [ "$title" != "$current" ]; then
  jq -nc --arg session "$session_id" --arg title "$title" --arg uuid "$(uuidgen | tr 'A-Z' 'a-z')" --arg timestamp "$(date -u +"%Y-%m-%dT%H:%M:%S.000Z")" \
    '{type: "custom-title", sessionId: $session, customTitle: $title, uuid: $uuid, timestamp: $timestamp}' >>"$transcript_path"
fi

tab_title="$title"
[ "${#tab_title}" -le "$MAX_LENGTH" ] || tab_title="${tab_title:0:$((MAX_LENGTH - 1))}…"

automatic="false"
if [ "$has_record" = "true" ] && [ "$bare_tab_name" = "$last_tab" ]; then
  automatic="true"
elif [[ "$bare_tab_name" =~ ^[0-9]+$ || "$bare_tab_name" == *" · Claude Code" || (-n "$folder" && "$bare_tab_name" == "$folder") ]]; then
  automatic="true"
fi

# Two agents of one space would read the same, the second tab keeps its own name.
IFS=$'\x1f' read -r -a others <<<"$other_tabs"
for other in "${others[@]}"; do
  [ "$(strip_color "$other")" = "$tab_title" ] && automatic="false"
done

new_tab="$last_tab"
if [ "$automatic" = "true" ]; then
  new_tab="$tab_title"
  [ "$bare_tab_name" != "$tab_title" ] && herdr-app "do" tab.rename --id "$tab_id" --name "${color}${tab_title}" >/dev/null 2>&1
fi

# The space name is recorded as the title even when a `/rename` was kept, a later
# rename of the space still reaches a session whose title is the space name.
{
  if [ "$title" = "$space_name" ]; then echo "$title"; else echo "$last_title"; fi
  echo "$new_tab"
} >"$LAST_FILE"
exit 0
