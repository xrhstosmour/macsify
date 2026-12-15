#!/bin/bash

# Checks `.config/agentic/hooks/herdr-application-title.sh`: a session takes its
# space's name as its title, an automatic tab follows it (cut to fit, tab color
# kept), the space is never renamed, a `/rename` and a tab renamed by hand are
# kept, a renamed space reaches the session, and nothing happens outside an app
# terminal. `herdr-app` is stubbed.

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$TESTS_SCRIPT_DIRECTORY/../.config/agentic/hooks/herdr-application-title.sh"

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

export TMPDIR="$TEST_DIRECTORY"
export PATH="$TEST_DIRECTORY/bin:$PATH"
export HC_TERMINAL_ID="t1"
failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

# The stub answers `ls` from `$APP_LS` and records every `do` call.
mkdir -p "$TEST_DIRECTORY/bin"
cat >"$TEST_DIRECTORY/bin/herdr-app" <<'STUB'
#!/bin/bash
if [ "$1" = "ls" ]; then cat "$APP_LS"; else echo "$*" >>"$APP_CALLS"; fi
STUB
chmod +x "$TEST_DIRECTORY/bin/herdr-app"
export APP_LS="$TEST_DIRECTORY/ls.json"
export APP_CALLS="$TEST_DIRECTORY/calls"

transcript="$TEST_DIRECTORY/transcript.jsonl"
payload="{\"transcript_path\":\"$transcript\",\"session_id\":\"s1\",\"cwd\":\"/home/someone/worktrees/macsify\"}"

# Usage: set_app <space name> <tab name>
set_app() {
  printf '{"spaces":[{"id":"sp1","name":"%s","tabs":[{"id":"tb1","name":"%s","terminals":[{"terminal":"t1"}]}]}]}' "$1" "$2" >"$APP_LS"
}

run_hook() {
  : >"$APP_CALLS"
  printf '%s' "$payload" | bash "$HOOK"
}

# Usage: session_title, prints the newest title in the transcript.
session_title() {
  grep '"type":"custom-title"' "$transcript" | tail -n 1 | jq -r .customTitle
}

# A session with an automatic title from before takes the space name, the tab follows.
echo '{"type":"user"}' >"$transcript"
echo '{"type":"custom-title","customTitle":"some-generated-slug"}' >>"$transcript"
set_app "herdr-enhancements" "macsify"
run_hook
[ "$(session_title)" = "herdr-enhancements" ] || fail "session did not take the space name, got $(session_title)"
grep -q 'tab.rename --id tb1 --name herdr-enhancements' "$APP_CALLS" || fail "automatic tab did not follow the space"
grep -q 'space.rename' "$APP_CALLS" && fail "the space was renamed"

# Same names again, nothing to do.
set_app "herdr-enhancements" "herdr-enhancements"
lines=$(wc -l <"$transcript")
run_hook
[ ! -s "$APP_CALLS" ] || fail "renamed again with the same name"
[ "$(wc -l <"$transcript")" = "$lines" ] || fail "wrote the same title again"

# A renamed space reaches the session and the tab, cut to fit.
set_app "a-much-longer-space-name-than-the-tab-fits" "herdr-enhancements"
run_hook
[ "$(session_title)" = "a-much-longer-space-name-than-the-tab-fits" ] || fail "renamed space did not reach the session"
grep -q -- '--name a-much-longer-space-name-th…' "$APP_CALLS" || fail "long name was not cut to fit the tab"

# A `/rename` is kept, the tab follows it.
echo '{"type":"custom-title","customTitle":"my-own-title"}' >>"$transcript"
set_app "a-much-longer-space-name-than-the-tab-fits" "a-much-longer-space-name-th…"
run_hook
[ "$(session_title)" = "my-own-title" ] || fail "a /rename was overwritten"
grep -q 'tab.rename --id tb1 --name my-own-title' "$APP_CALLS" || fail "tab did not follow the /rename"

# A tab renamed by hand is kept, the color on an automatic tab too.
rm -f "$TEST_DIRECTORY"/herdr-application-session-title-*
set_app "🟢 planning" "my own tab"
run_hook
grep -q 'tab.rename' "$APP_CALLS" && fail "a tab renamed by hand was overwritten"
[ "$(session_title)" = "planning" ] || fail "the space color reached the session title"
rm -f "$TEST_DIRECTORY"/herdr-application-session-title-*
set_app "planning" "🟢 macsify · Claude Code"
run_hook
grep -q -- '--name 🟢 planning' "$APP_CALLS" || fail "tab color was lost"

# A second agent of one space keeps its own tab name, two rows must not read the same.
rm -f "$TEST_DIRECTORY"/herdr-application-session-title-*
printf '{"spaces":[{"id":"sp1","name":"planning","tabs":[{"id":"tb0","name":"🟡 planning","terminals":[{"terminal":"t0"}]},{"id":"tb1","name":"2","terminals":[{"terminal":"t1"}]}]}]}' >"$APP_LS"
run_hook
grep -q 'tab.rename' "$APP_CALLS" && fail "a second tab took the name of a sibling tab"

# Outside an app terminal nothing happens.
unset HC_TERMINAL_ID
rm -f "$TEST_DIRECTORY"/herdr-application-session-title-*
set_app "elsewhere" "macsify"
lines=$(wc -l <"$transcript")
run_hook
[ ! -s "$APP_CALLS" ] || fail "renamed outside an app terminal"
[ "$(wc -l <"$transcript")" = "$lines" ] || fail "titled a session outside an app terminal"

if [ "$failures" -gt 0 ]; then
  exit 1
fi

echo "PASS: Herdr application title hook"
