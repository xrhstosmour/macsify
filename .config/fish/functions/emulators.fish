# Function to disable audio for all existing `Android` emulators.
# Usage:
#   disable_android_emulators_audio
function disable_android_emulators_audio
    for line in (find ~/.android/avd -name "config.ini")
        # The old lines are dropped, only appending would add two more on every run.
        set -l settings (grep -vE '^(hw\.)?audio' "$line"); or continue
        printf '%s\n' $settings "hw.audioInput=no" "hw.audioOutput=no" >"$line"
    end
end

# Function to launch the `Android` emulator created by `setup/mobile.sh`.
# Usage:
#   open_android_emulator
function open_android_emulator
    # The same `AVD` cannot run twice, `Flutter` errors out instead of focusing
    # the window that is already open.
    if not pgrep -qf "qemu-system.* -avd pixel_10_pro"
        flutter emulators --launch pixel_10_pro
    end
end

# Function to boot the iOS simulator created by `setup/mobile.sh` and bring its
# window to the front.
# Usage:
#   open_ios_emulator
function open_ios_emulator
    # Booting an already booted device is an error worth ignoring.
    xcrun simctl boot "iPhone 18 Pro" 2>/dev/null

    # `Xcode` 27 dropped `Simulator.app`, `DeviceHub` hosts the simulator window
    # in its place. Opened by bundle identifier so the `Xcode` location does not
    # matter.
    open -b com.apple.dt.Devices
end

# Function to shut down every booted iOS simulator and `Android` emulator, a
# booted one holds gigabytes of memory for days after its window is closed.
# Usage:
#   shutdown_emulators
function shutdown_emulators
    # Every Mac has `xcrun`, `simctl` comes only with `Xcode`.
    if command -q xcrun; and xcrun --find simctl >/dev/null 2>&1
        xcrun simctl shutdown all
    end

    # Any `adb` call starts its background server, so it is asked only when an emulator runs.
    if command -q adb; and pgrep -qf qemu-system
        # Only `emulator-` serials, a connected phone is never touched.
        for serial in (adb devices | string match -r --groups-only '^(emulator-\d+)\s')
            adb -s $serial emu kill
        end
    end
end
