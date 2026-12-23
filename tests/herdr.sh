#!/bin/bash

# Checks `settings/herdr.sh`: every pinned mod is copied from a checkout at its
# pinned commit, also before the app is installed, an installed mod folder is
# never overwritten, and a mod that fails `herdr-app check` is reported. Runs
# with a temporary home and fake `git` and `herdr-app`, so nothing touches the
# network or the real configuration.

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HERDR_APPLICATION_SCRIPT="$TESTS_SCRIPT_DIRECTORY/../settings/herdr.sh"

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

export HOME="$TEST_DIRECTORY/home"
unset HERDR_APPLICATION_HOME
MODS_DIRECTORY="$HOME/.config/herdr-app/mods"
FAKE_BINARIES="$TEST_DIRECTORY/bin"
CALLS="$TEST_DIRECTORY/calls"
# Not installed until a case creates it, the script only sees the system folders
# and this one, so no run depends on a `herdr-app` of the host's `PATH`.
FAKE_APPLICATION="$FAKE_BINARIES/herdr-app"
mkdir -p "$FAKE_BINARIES"
failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

# `clone` makes a checkout holding every mod folder, `checkout` records the commit.
cat >"$FAKE_BINARIES/git" <<'FAKE'
#!/bin/bash
if [ "$1" = "clone" ] && [ -n "$FAIL_CLONE" ] && [[ "$2$3" == *"$FAIL_CLONE"* ]]; then
  exit 128
elif [ "$1" = "clone" ]; then
  for folder in reviewer git-graph open-vscode; do
    mkdir -p "${!#}/mods/$folder"
    echo '{}' >"${!#}/mods/$folder/mod.json"
  done
elif [ "$1" = "-C" ] && [ "$3" = "checkout" ]; then
  echo "checkout $5" >>"$CALLS"
fi
FAKE

# The app counts as closed unless a case says otherwise, so no run depends on the host's processes.
printf '#!/bin/bash\nexit 1\n' >"$FAKE_BINARIES/pgrep"

chmod +x "$FAKE_BINARIES"/*
# The one real tool outside the system folders the script needs, linked after the `chmod` above.
ln -s "$(command -v jq)" "$FAKE_BINARIES/jq"
export CALLS

run_script() {
  PATH="$FAKE_BINARIES:/usr/bin:/bin" bash "$HERDR_APPLICATION_SCRIPT" 2>&1
}

# Without the app every mod still goes in at its pinned commit, unchecked.
output=$(run_script)
grep -q "Mod checks skipped" <<<"$output" || fail "a missing app was not reported"
for folder in reviewer git-graph open-vscode; do
  [ -f "$MODS_DIRECTORY/$folder/mod.json" ] || fail "the '$folder' mod was not copied"
done
for commit in $(grep -oE '\b[0-9a-f]{40}\b' "$HERDR_APPLICATION_SCRIPT"); do
  grep -q "^checkout $commit$" "$CALLS" || fail "a mod was not checked out at its pinned commit $commit"
done
grep -q '^check ' "$CALLS" && fail "a mod was checked without 'herdr-app' installed"
for folder in tmux-prefix space-folders agents-compact tabs-inline worktree-developer worktree-cleanup repository-sync tab-names pull-request; do
  [ -f "$MODS_DIRECTORY/$folder/mod.json" ] || fail "the vendored '$folder' mod was not copied"
done

# Worktrees of the `worktree` mod land in `~/Developer/worktrees` through a link.
[ "$(readlink "$HOME/.herdr/worktrees")" = "$HOME/Developer/worktrees" ] || fail "the worktrees folder of 'herdr' was not linked"

# The app is installed now, a second run does not touch the installed mods.
cat >"$FAKE_APPLICATION" <<'FAKE'
#!/bin/bash
echo "$1 $2" >>"$CALLS"
[ "$1" = "status" ] && echo "$FAKE_STATUS"
[ -z "$FAIL_CHECK" ] || [ "$(basename "$2")" != "$FAIL_CHECK" ]
FAKE
chmod +x "$FAKE_APPLICATION"
echo "mine" >"$MODS_DIRECTORY/reviewer/edited"
: >"$CALLS"
run_script >/dev/null
[ -f "$MODS_DIRECTORY/reviewer/edited" ] || fail "an installed mod folder was overwritten"
grep -q '^checkout' "$CALLS" && fail "an installed mod was fetched again"

# Installed mods are checked too, and a stale vendored mod is refreshed.
echo "stale" >"$MODS_DIRECTORY/tab-names/mod.json"
: >"$CALLS"
run_script >/dev/null
grep -q "^check .*/reviewer$" "$CALLS" || fail "an installed mod was not checked"
cmp -s "$MODS_DIRECTORY/tab-names/mod.json" "$TESTS_SCRIPT_DIRECTORY/../.config/herdr-app/mods/tab-names/mod.json" || fail "a vendored mod was not refreshed"

# The replaced `roundup` mods are removed from a machine that installed them.
mkdir -p "$MODS_DIRECTORY/roundup" "$MODS_DIRECTORY/roundup-dry"
run_script >/dev/null
[ -d "$MODS_DIRECTORY/roundup" ] && fail "the replaced roundup mod was kept"
[ -d "$MODS_DIRECTORY/roundup-dry" ] && fail "the replaced roundup-dry mod was kept"

# The layout is switched only while the app runs on another one, the fake `pgrep` stands in for it.
: >"$CALLS"
run_script >/dev/null
grep -q '^do layout.switch' "$CALLS" && fail "the layout was switched while the app was closed"
printf '#!/bin/bash\nexit 0\n' >"$FAKE_BINARIES/pgrep"
: >"$CALLS"
FAKE_STATUS='{"layout":"main"}' run_script >/dev/null
grep -q '^do layout.switch' "$CALLS" || fail "the layout was not switched while the app ran on another one"
: >"$CALLS"
FAKE_STATUS='{"layout":"workbench"}' run_script >/dev/null
grep -q '^status' "$CALLS" || fail "the layout of the running app was not read"
grep -q '^do layout.switch' "$CALLS" && fail "the layout was switched while the app was already on it"
: >"$CALLS"
FAKE_STATUS='not json' run_script >/dev/null
grep -q '^do layout.switch' "$CALLS" || fail "an unreadable status kept the layout from being switched"
printf '#!/bin/bash\nexit 1\n' >"$FAKE_BINARIES/pgrep"

# A closed app starts on the layout the file names, the rest of the file stays.
SHARED_FILE="$HOME/.config/herdr-app/shared.json"
rm -f "$SHARED_FILE"
run_script >/dev/null
[ "$(jq -r '.layout' "$SHARED_FILE")" = "workbench" ] || fail "a missing state file did not get the layout"
echo '{"sidebar.width":300,"layout":"main"}' >"$SHARED_FILE"
run_script >/dev/null
[ "$(jq -r '.layout' "$SHARED_FILE")" = "workbench" ] || fail "the layout of an existing state file was not set"
[ "$(jq -r '."sidebar.width"' "$SHARED_FILE")" = "300" ] || fail "setting the layout dropped other state"
echo 'not json' >"$SHARED_FILE"
output=$(run_script)
[ "$(cat "$SHARED_FILE")" = "not json" ] || fail "an invalid state file was overwritten"
grep -q "Could not set the 'workbench' layout" <<<"$output" || fail "an invalid state file was not reported"

# A real worktrees folder is never replaced by the link.
rm "$HOME/.herdr/worktrees"
mkdir -p "$HOME/.herdr/worktrees/kept"
output=$(run_script)
[ -d "$HOME/.herdr/worktrees/kept" ] || fail "a real worktrees folder was replaced"
grep -q "is a real folder" <<<"$output" || fail "a real worktrees folder was not reported"
rm -rf "$HOME/.herdr/worktrees"

# A mod failing its check is reported, the rest still install.
rm -rf "$MODS_DIRECTORY/open-vscode"
: >"$CALLS"
output=$(FAIL_CHECK=open-vscode run_script)
grep -q "'open-vscode' mod fails its check" <<<"$output" || fail "a failing mod check was not reported"

# A repository that cannot be cloned is reported, the other mods still install.
rm -rf "$MODS_DIRECTORY/reviewer" "$MODS_DIRECTORY/git-graph"
output=$(FAIL_CLONE=herdr-reviewer run_script)
grep -q "Could not fetch 'vytasgavelis/herdr-reviewer'" <<<"$output" || fail "a failing clone was not reported"
[ -d "$MODS_DIRECTORY/reviewer" ] && fail "a mod was installed from a failed clone"
[ -f "$MODS_DIRECTORY/git-graph/mod.json" ] || fail "a failing clone stopped the other mods"

[ "$failures" = "0" ] && echo "herdr-application: all checks passed"
exit "$failures"
