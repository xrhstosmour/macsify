#!/bin/bash
# Claude Code status line, one line: branch, session name, model and effort,
# context, then the 5h and 7d rate limits. Reads the session JSON Claude Code
# pipes on stdin, so it needs only `jq` and `git`, no plugin or runtime.
# Colors follow the `claude-hud` plugin it replaced, except the rate limit
# warning is yellow, its magenta would match the purple model.

set -e

# The session name is cut and measured by character, which bash does only
# under a UTF-8 locale, a Greek title would otherwise be cut mid-character.
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
  *[Uu][Tt][Ff]-8 | *[Uu][Tt][Ff]8) ;;
  *)
    utf8=$(locale -a 2>/dev/null | grep -i -m 1 -E '^(C|en_US)\.utf-?8$' || true)
    [ -z "$utf8" ] || export LC_ALL="$utf8"
    ;;
esac

input=$(cat)

# One `jq` call for every field, joined with the unit separator since `read`
# collapses empty tab separated fields and would shift the ones after them.
IFS=$'\x1f' read -r directory transcript model effort context five_hour five_hour_reset seven_day seven_day_reset < <(jq -r '
  def number: if type == "number" then round | tostring else "" end;
  [
    (.workspace.current_dir // .cwd // ""),
    (.transcript_path // ""),
    (.model.display_name // .model.id // ""),
    (if (.effort | type) == "object" then (.effort.level // "") else (.effort // "") end),
    (.context_window.used_percentage | number),
    (.rate_limits.five_hour.used_percentage | number),
    (.rate_limits.five_hour.resets_at | number),
    (.rate_limits.seven_day.used_percentage | number),
    (.rate_limits.seven_day.resets_at | number)
  ] | join("\u001f")
' <<<"$input")

reset=$'\033[0m'
dim=$'\033[2m'
bold=$'\033[1m'
red=$'\033[31m'
green=$'\033[32m'
yellow=$'\033[33m'
magenta=$'\033[35m'
cyan=$'\033[36m'
blue=$'\033[94m'

branch=""
if [ -n "$directory" ]; then
  branch=$(git -C "$directory" --no-optional-locks branch --show-current 2>/dev/null || true)
  [ -n "$branch" ] || branch=$(git -C "$directory" --no-optional-locks rev-parse --short HEAD 2>/dev/null || true)
fi

# A `/rename` title, or one `auto-session-title.sh` wrote, wins over the slug
# Claude Code names every session with, the same order `claude-hud` used and
# `claude_session_list` in `.config/fish/functions/agentic.fish` follows.
# Transcripts reach gigabytes and this runs every refresh, so the title, the
# slug and the size already scanned are cached per session, and each run
# reads only the bytes added since. The 4096 byte overlap catches a title line
# that was still being written on the last run. The compaction count reads
# only the new bytes, the overlap would count a boundary twice, and it backs
# the split-session rule in `standards.md` Context Management.
session=""
compactions=0
if [ -f "$transcript" ]; then
  cache="${TMPDIR:-/tmp}/agentic-statusline-$(basename "$transcript" .jsonl)"
  size=$(wc -c <"$transcript" | tr -d ' ')
  scanned=0 title="" slug=""
  [ ! -f "$cache" ] || IFS=$'\x1f' read -r scanned title slug compactions <"$cache" || true
  case "$scanned" in "" | *[!0-9]*) scanned=0 ;; esac
  # A cache without a count predates it, start over so the count is whole. A
  # leading zero would make the arithmetic below read the count as octal.
  case "$compactions" in "" | *[!0-9]* | 0?*) scanned=0 compactions=0 ;; esac
  # A transcript smaller than what was scanned was rewritten, start over.
  [ "$scanned" -le "$size" ] || scanned=0 title="" slug="" compactions=0
  # A last line still being written waits for the next run, a compaction cut
  # in half would otherwise fall before the next scan's start and be missed.
  [ -z "$(tail -c 1 "$transcript")" ] || size=$scanned
  if [ "$scanned" -lt "$size" ]; then
    added=$(tail -c +$((scanned + 1)) "$transcript" | grep -c -F '"subtype":"compact_boundary"' || true)
    compactions=$((compactions + ${added:-0}))
    start=$((scanned > 4096 ? scanned - 4095 : 1))
    # Control characters are dropped, a title must not move the cursor or
    # retitle the terminal.
    latest=$(tail -c +"$start" "$transcript" | grep -F '"custom-title"' | tail -n 1 | jq -r '.customTitle // empty' 2>/dev/null | tr -d '[:cntrl:]' || true)
    [ -z "$latest" ] || title=$latest
    latest=$(tail -c 1000000 "$transcript" | grep -o '"slug":"[^"]*"' | tail -n 1 | cut -d '"' -f 4 || true)
    [ -z "$latest" ] || slug=$latest
    printf '%s\x1f%s\x1f%s\x1f%s\n' "$size" "$title" "$slug" "$compactions" >"$cache.$$" && mv -f "$cache.$$" "$cache"
  fi
  session=${title:-$slug}
  [ "${#session}" -le 40 ] || session="${session:0:39}…"
fi

# Usage:
#   context_color <percent>
context_color() {
  if [ "$1" -ge 85 ]; then echo "$red"; elif [ "$1" -ge 70 ]; then echo "$yellow"; else echo "$green"; fi
}

# Usage:
#   limit_color <percent> <color below the warning>
limit_color() {
  if [ "$1" -ge 90 ]; then echo "$red"; elif [ "$1" -ge 75 ]; then echo "$yellow"; else echo "$2"; fi
}

# The time left only matters once a limit is close, so it shows from 65%.
# Usage:
#   time_left <percent> <reset epoch seconds>
time_left() {
  [ -n "$2" ] && [ "$1" -ge 65 ] || return 0
  local seconds=$(($2 - $(date +%s)))
  [ "$seconds" -gt 0 ] || return 0
  if [ "$seconds" -ge 86400 ]; then
    echo " ($((seconds / 86400))d $((seconds % 86400 / 3600))h)"
  elif [ "$seconds" -ge 3600 ]; then
    echo " ($((seconds / 3600))h $((seconds % 3600 / 60))m)"
  else
    echo " ($((seconds / 60))m)"
  fi
}

# Each segment keeps its colored text and its visible text, the visible one
# sets the width. Index order is display order, bash 3.2 has no maps.
texts=()
plains=()
add_segment() {
  texts[$1]=$2
  plains[$1]=$3
}

[ -z "$branch" ] || add_segment 0 "${bold}${yellow}${branch}${reset}" "$branch"
[ -z "$session" ] || add_segment 1 "${dim}${session}${reset}" "$session"
if [ -n "$model" ]; then
  model=${model%% *}
  effort_text=${effort:+ $effort}
  add_segment 2 "${magenta}${model}${reset}${dim}${effort_text}${reset}" "${model}${effort_text}"
fi
if [ -n "$context" ]; then
  # Two compactions is the split point, so the count turns red there.
  compacted=""
  [ "$compactions" -eq 0 ] || compacted=" ${compactions}x compacted"
  compacted_color=$yellow
  [ "$compactions" -lt 2 ] || compacted_color=$red
  add_segment 3 "${dim}ctx ${reset}${bold}$(context_color "$context")${context}%${reset}${compacted_color}${compacted}${reset}" "ctx ${context}%${compacted}"
fi
if [ -n "$five_hour" ]; then
  left=$(time_left "$five_hour" "$five_hour_reset")
  add_segment 4 "${dim}5h: ${reset}${bold}$(limit_color "$five_hour" "$blue")${five_hour}%${reset}${dim}${left}${reset}" "5h: ${five_hour}%${left}"
fi
if [ -n "$seven_day" ]; then
  left=$(time_left "$seven_day" "$seven_day_reset")
  add_segment 5 "${dim}7d: ${reset}${bold}$(limit_color "$seven_day" "$cyan")${seven_day}%${reset}${dim}${left}${reset}" "7d: ${seven_day}%${left}"
fi

# Claude Code does not always pass `COLUMNS`, so the terminal is asked
# directly. It pads the status line, the 4 columns keep the text off the edge.
columns=${COLUMNS:-}
case "$columns" in "" | *[!0-9]*) columns=$({ stty size </dev/tty; } 2>/dev/null | awk '{print $2}') ;; esac
case "$columns" in "" | *[!0-9]*) columns=120 ;; esac
columns=$((columns > 4 ? columns - 4 : 1))

width() {
  local total=0 count=0 index
  for index in "${!plains[@]}"; do
    total=$((total + ${#plains[$index]}))
    count=$((count + 1))
  done
  echo $((count > 1 ? total + 3 * (count - 1) : total))
}

# Narrow terminals lose 7d first, then the model, then the session name.
for index in 5 2 1; do
  [ "$(width)" -gt "$columns" ] || break
  unset "texts[$index]" "plains[$index]"
done

line=""
for index in "${!texts[@]}"; do
  [ -z "$line" ] || line+="${dim} │ ${reset}"
  line+=${texts[$index]}
done
printf '%s\n' "$line"
