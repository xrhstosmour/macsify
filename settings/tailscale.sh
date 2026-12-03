#!/bin/bash

# Catch exit signal (`CTRL` + `C`) to terminate the whole script.
trap "exit" INT

# Terminate script on error.
set -e

# Constant variable of the scripts' working directory to use for relative paths.
TAILSCALE_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Import functions and flags.
source "$TAILSCALE_SCRIPT_DIRECTORY/../helpers/logs.sh"

# The open source `tailscaled` from the `tailscale` formula, not `Tailscale.app`, because only it
# can be a Tailscale SSH server. SSH then answers on the tailnet only, macOS Remote Login stays off,
# so port 22 never opens on the local network, and the tailnet policy decides which device may log in.

if ! command -v tailscale &>/dev/null; then
    log_warning "'tailscale' not found, skipping Tailscale SSH."
    exit 0
fi

# Both variants at once can stop the network extension, Tailscale's switch steps need a reboot.
if [ -d "/Applications/Tailscale.app" ]; then
    log_warning "'Tailscale.app' is still installed, remove it, empty the Trash, reboot and rerun this script."
    exit 0
fi

# Everything root runs sits in root owned folders, never in `/opt/homebrew` or `~/.config`, which any process of the
# user can write, so none can swap what root runs between runs. The copies trust the sources at the moment of a run,
# so rerun only after a `brew upgrade` you started. The socket and state folder is root only, since `tailscaled` lets
# every `admin` user change its settings, so only `sudo` reaches it. `/var/run` is emptied at boot and `tailscaled`
# would remake the folder open to all, so it lives in `/var/db`, and both folders are set again on every run.
# Keep the paths in sync with `tailscale` in `.config/fish/functions/files.fish`, the `tailscale` command in
# `.config/agentic/instructions/communication.md`, and `.config/agentic/skills/audit-tailscale/SKILL.md`.
ROOT_DIRECTORY="/Library/Tailscaled"
SOCKET_DIRECTORY="/var/db/tailscaled"
SOCKET="$SOCKET_DIRECTORY/tailscaled.socket"
DAEMON_LABEL="com.tailscale.tailscaled"
DAEMON_PLIST="/Library/LaunchDaemons/$DAEMON_LABEL.plist"
AWAKE_LABEL="com.local.TailscaleAwake"
AWAKE_PLIST="/Library/LaunchDaemons/$AWAKE_LABEL.plist"
BREW_BINARIES="$(brew --prefix tailscale)/bin"

sudo mkdir -p "$ROOT_DIRECTORY" "$SOCKET_DIRECTORY"
sudo chown root:wheel "$ROOT_DIRECTORY" "$SOCKET_DIRECTORY"
sudo chmod 755 "$ROOT_DIRECTORY"
sudo chmod 700 "$SOCKET_DIRECTORY"

# Copies a file to a root owned path when it differs, and tells the caller with its exit status.
# Usage:
#   install_root_file <source> <destination> <mode>
install_root_file() {
    if cmp -s "$1" "$2"; then
        return 1
    fi
    sudo install -o root -g wheel -m "$3" "$1" "$2"
}

# Runs the root owned `tailscale` against the root only socket.
# Usage:
#   tailscale_root <arguments>...
tailscale_root() {
    sudo "$ROOT_DIRECTORY/tailscale" --socket="$SOCKET" "$@"
}

# Turns Tailscale SSH off and removes the awake daemon, for every path that ends before the policy refuses root.
# Usage:
#   disable_ssh
disable_ssh() {
    if ! tailscale_root set --ssh=false; then
        log_warning "Could not turn Tailscale SSH off, run 'tailscale set --ssh=false' in fish."
    fi
    sudo launchctl bootout "system/$AWAKE_LABEL" 2>/dev/null || true
    sudo rm -f "$AWAKE_PLIST"
}

# `KeepAlive` restarts `tailscaled` after a crash, without it the Mac stays unreachable until a reboot. The state, with
# the node key and `RunSSH`, sits in the root only folder too, never in the `/Library/Tailscale` default. No log file,
# `launchd` cannot rotate one without a restart that ends SSH sessions, `tailscale debug daemon-logs` streams it live.
DAEMON_TEMPORARY=$(mktemp)
trap 'rm -f "$DAEMON_TEMPORARY"' EXIT
cat > "$DAEMON_TEMPORARY" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$DAEMON_LABEL</string>
    <key>ProgramArguments</key><array><string>$ROOT_DIRECTORY/tailscaled</string><string>--socket=$SOCKET</string><string>--statedir=$SOCKET_DIRECTORY</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
</dict>
</plist>
EOF

# The formula's own `brew services` daemon runs `tailscaled` from `/opt/homebrew` with the open default socket,
# and two daemons fight over one network interface, so it goes before ours starts.
if [ -f /Library/LaunchDaemons/homebrew.mxcl.tailscale.plist ]; then
    log_info "Removing the 'brew services' Tailscale daemon..."
    sudo launchctl bootout system/homebrew.mxcl.tailscale 2>/dev/null || true
    sudo rm -f /Library/LaunchDaemons/homebrew.mxcl.tailscale.plist
fi

# Rerun after `brew upgrade tailscale`, the copies are refreshed only when they differ.
daemon_changed=false
if install_root_file "$BREW_BINARIES/tailscaled" "$ROOT_DIRECTORY/tailscaled" 755; then daemon_changed=true; fi
if install_root_file "$BREW_BINARIES/tailscale" "$ROOT_DIRECTORY/tailscale" 755; then daemon_changed=true; fi
if install_root_file "$DAEMON_TEMPORARY" "$DAEMON_PLIST" 644; then daemon_changed=true; fi
rm -f "$DAEMON_TEMPORARY"
if [ "$daemon_changed" = true ] || ! sudo launchctl print "system/$DAEMON_LABEL" &>/dev/null; then
    log_info "Starting the 'tailscaled' system daemon..."
    sudo launchctl bootout "system/$DAEMON_LABEL" 2>/dev/null || true
    sudo launchctl bootstrap system "$DAEMON_PLIST"
fi

# Remote Login answers on every network, Wi-Fi included, so it stays off and SSH answers on the tailnet only.
# Only root sees every system service, a plain `launchctl print` answers "could not find service" for a running sshd.
if sudo launchctl print system/com.openssh.sshd &>/dev/null; then
    log_info "Turning off Remote Login..."
    sudo systemsetup -f -setremotelogin off || true
    if sudo launchctl print system/com.openssh.sshd &>/dev/null; then
        log_warning "Remote Login is still on, turn it off in System Settings, General, Sharing."
    fi
fi

# The daemon needs a moment after a start before it answers.
state=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
    state=$(tailscale_root status --json 2>/dev/null | jq -r '.BackendState // empty') || true
    if [ -n "$state" ] && [ "$state" != "NoState" ]; then
        break
    fi
    sleep 1
done

# SSH stays off until the gate below passes on this run, so a policy changed since the last run never serves a login
# meanwhile.
if [ -n "$state" ]; then
    tailscale_root set --ssh=false
fi

if [ "$state" = "NeedsLogin" ] || [ "$state" = "NoState" ] || [ -z "$state" ]; then
    if [ ! -t 0 ]; then
        log_warning "Tailscale is not signed in and there is no terminal, run 'tailscale up' in fish and rerun this script."
        disable_ssh
        exit 0
    fi
    log_info "Signing in to Tailscale, open the link it prints..."
    if ! tailscale_root up; then
        log_warning "Tailscale sign in did not finish, run 'tailscale up' in fish and rerun this script."
        disable_ssh
        exit 0
    fi
fi

# Re-running it is harmless, it only sets the preference again. Until the policy refuses root, any exit, Ctrl+C or a
# failed command included, turns it off again.
trap disable_ssh EXIT
log_info "Turning on Tailscale SSH..."
tailscale_root set --ssh

# Tailscale's default policy lets your own devices log in as root, so SSH stays off until the policy refuses it, and
# until every rule asks for the browser sign-in of a `check` rule and names the devices it lets in.
# The rule lives in the awake script, which keeps checking after this run, so its root owned copy goes in first.
awake_changed=false
if install_root_file "$TAILSCALE_SCRIPT_DIRECTORY/tailscale-awake.sh" "$ROOT_DIRECTORY/tailscale-awake.sh" 755; then awake_changed=true; fi
ssh_verdict="unknown"
for _ in 1 2 3 4 5 6 7 8 9 10; do
    ssh_verdict=$(sudo /bin/bash "$ROOT_DIRECTORY/tailscale-awake.sh" "$ROOT_DIRECTORY/tailscale" "$SOCKET" verdict)
    if [ "$ssh_verdict" != "unknown" ]; then
        break
    fi
    sleep 1
done
if [ "$ssh_verdict" != "safe" ]; then
    if [ "$ssh_verdict" = "root" ]; then
        log_warning "The tailnet policy lets devices log in as root, Tailscale SSH stays off, fix it with '/audit-tailscale' and rerun."
    elif [ "$ssh_verdict" = "open" ]; then
        log_warning "The tailnet policy lets devices in without the browser sign-in or lets any device in, Tailscale SSH stays off, fix it with '/audit-tailscale' and rerun."
    else
        log_warning "Could not read the tailnet SSH policy, Tailscale SSH stays off, check it with '/audit-tailscale' and rerun."
    fi
    exit 0
fi
trap - EXIT
log_success "Tailscale SSH is on, the tailnet policy decides who may log in."

# A sleeping Mac answers no login, so it stays awake while Tailscale is connected and plugged in.
# A root daemon, since only root reaches the socket, so its script is a root owned copy too.
AWAKE_TEMPORARY=$(mktemp)
trap 'rm -f "$AWAKE_TEMPORARY"' EXIT
cat > "$AWAKE_TEMPORARY" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$AWAKE_LABEL</string>
    <key>ProgramArguments</key><array><string>/bin/bash</string><string>$ROOT_DIRECTORY/tailscale-awake.sh</string><string>$ROOT_DIRECTORY/tailscale</string><string>$SOCKET</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
</dict>
</plist>
EOF
if install_root_file "$AWAKE_TEMPORARY" "$AWAKE_PLIST" 644; then awake_changed=true; fi
rm -f "$AWAKE_TEMPORARY"
if [ "$awake_changed" = true ] || ! sudo launchctl print "system/$AWAKE_LABEL" &>/dev/null; then
    log_info "Keeping the Mac awake while Tailscale is connected..."
    sudo launchctl bootout "system/$AWAKE_LABEL" 2>/dev/null || true
    sudo launchctl bootstrap system "$AWAKE_PLIST"
fi
