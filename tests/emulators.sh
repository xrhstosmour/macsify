#!/bin/bash

# Checks `shutdown_emulators` in `.config/fish/functions/emulators.fish`: every iOS
# simulator and every running `Android` emulator is shut down, a connected phone is
# never touched, and a Mac with only `Xcode` or only the `Android` emulator gets no
# error. `xcrun` and `adb` are stubs that record their arguments. Needs `fish`.

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
FUNCTIONS="$TESTS_SCRIPT_DIRECTORY/../.config/fish/functions/emulators.fish"

if ! command -v fish >/dev/null 2>&1; then
  echo "SKIP: fish not found"
  exit 0
fi
FISH=$(command -v fish)

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

mkdir -p "$TEST_DIRECTORY/xcode" "$TEST_DIRECTORY/no-xcode" "$TEST_DIRECTORY/android" "$TEST_DIRECTORY/home"
export CALLS="$TEST_DIRECTORY/calls"
failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

cat >"$TEST_DIRECTORY/xcode/xcrun" <<'STUB'
#!/bin/bash
if [ "$1" = "--find" ]; then
  echo "/Applications/Xcode.app/Contents/Developer/usr/bin/$2"
  exit 0
fi
echo "xcrun $*" >>"$CALLS"
STUB

# What `xcrun` answers with only the command line tools installed.
cat >"$TEST_DIRECTORY/no-xcode/xcrun" <<'STUB'
#!/bin/bash
echo 'xcrun: error: unable to find utility "simctl", not a developer tool or in PATH' >&2
exit 72
STUB

# Two emulators, one still starting, a phone on USB and one over Wi-Fi.
cat >"$TEST_DIRECTORY/android/adb" <<'STUB'
#!/bin/bash
if [ "$1" = "devices" ]; then
  printf 'List of devices attached\nemulator-5554\tdevice\nemulator-5556\toffline\nR5CT1234567\tdevice\n192.0.2.10:5555\tdevice\n\n'
  exit 0
fi
echo "adb $*" >>"$CALLS"
STUB
chmod +x "$TEST_DIRECTORY"/*/xcrun "$TEST_DIRECTORY/android/adb"

# Runs the function with only the given stub folders on `PATH`.
shutdown_with() {
  : >"$CALLS"
  HOME="$TEST_DIRECTORY/home" PATH="$1" "$FISH" -N -c "source $FUNCTIONS; shutdown_emulators" 2>&1
}

# Compares the calls and the output of one kind of Mac with what is expected.
expect_shutdown() {
  local description="$1" path="$2" expected="$3" output
  output=$(shutdown_with "$path")
  [ -z "$output" ] || fail "$description: printed: $output"
  [ "$(cat "$CALLS")" = "$expected" ] || fail "$description: expected '$expected', got '$(cat "$CALLS")'"
}

simulators='xcrun simctl shutdown all'
emulators='adb -s emulator-5554 emu kill
adb -s emulator-5556 emu kill'

expect_shutdown "both tools" "$TEST_DIRECTORY/xcode:$TEST_DIRECTORY/android" "$simulators
$emulators"
expect_shutdown "only Xcode" "$TEST_DIRECTORY/xcode" "$simulators"
expect_shutdown "only the Android emulator" "$TEST_DIRECTORY/no-xcode:$TEST_DIRECTORY/android" "$emulators"

if [ "$failures" -gt 0 ]; then
  exit 1
fi

echo "PASS: Shut down emulators"
