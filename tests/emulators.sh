#!/bin/bash

# Checks `shutdown_emulators` in `.config/fish/functions/emulators.fish`: every iOS
# simulator and every running `Android` emulator is shut down, a connected phone is
# never touched, and a Mac with only `Xcode` or only the `Android` emulator gets no
# error. With no emulator running `adb` is never called, any call starts its server.
# `xcrun` and `adb` are stubs that record their arguments. It also checks that
# `disable_android_emulators_audio` replaces the audio values of an emulator and
# keeps the rest of its configuration. Needs `fish`.

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
FUNCTIONS="$TESTS_SCRIPT_DIRECTORY/../.config/fish/functions/emulators.fish"

if ! command -v fish >/dev/null 2>&1; then
  echo "SKIP: fish not found"
  exit 0
fi
FISH=$(command -v fish)

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

mkdir -p "$TEST_DIRECTORY/xcode" "$TEST_DIRECTORY/no-xcode" "$TEST_DIRECTORY/android" "$TEST_DIRECTORY/android-idle" "$TEST_DIRECTORY/home"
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

# What the first `adb` call prints while it starts the server.
cat >"$TEST_DIRECTORY/android-idle/adb" <<'STUB'
#!/bin/bash
echo '* daemon not running; starting now at tcp:5037' >&2
echo "adb $*" >>"$CALLS"
STUB

# `pgrep` decides whether an emulator runs.
printf '#!/bin/bash\nexit 0\n' >"$TEST_DIRECTORY/android/pgrep"
printf '#!/bin/bash\nexit 1\n' >"$TEST_DIRECTORY/android-idle/pgrep"
chmod +x "$TEST_DIRECTORY"/*/xcrun "$TEST_DIRECTORY"/*/adb "$TEST_DIRECTORY"/*/pgrep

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
expect_shutdown "no Android emulator running" "$TEST_DIRECTORY/xcode:$TEST_DIRECTORY/android-idle" "$simulators"

# Run twice, a second run must not add the lines again.
configuration="$TEST_DIRECTORY/home/.android/avd/test.avd/config.ini"
mkdir -p "$(dirname "$configuration")"
printf 'avd.id=test\nhw.audioInput=yes\nhw.audioOutput = yes\nhw.ramSize=2048\n' >"$configuration"
for _ in 1 2; do
  HOME="$TEST_DIRECTORY/home" "$FISH" -N -c "source $FUNCTIONS; disable_android_emulators_audio"
done
expected='avd.id=test
hw.ramSize=2048
hw.audioInput=no
hw.audioOutput=no'
[ "$(cat "$configuration")" = "$expected" ] || fail "emulator audio: expected '$expected', got '$(cat "$configuration")'"

if [ "$failures" -gt 0 ]; then
  exit 1
fi

echo "PASS: Shut down emulators"
