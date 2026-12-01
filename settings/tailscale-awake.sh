#!/bin/bash

# Keeps the Mac from sleeping while Tailscale is connected and it is plugged in,
# since a sleeping Mac answers no Tailscale SSH login. On battery it sleeps as
# usual, so it never runs flat. The display still sleeps and the screen still
# locks. Run as root by the `com.local.TailscaleAwake` launch daemon that
# `settings/tailscale.sh` installs, since only root reaches the socket.
# It also turns Tailscale SSH off once a tailnet policy rule allows root, so a
# policy changed after `settings/tailscale.sh` ran is caught within minutes.
# Usage:
#   tailscale-awake.sh /Library/Tailscaled/tailscale /var/db/tailscaled/tailscaled.socket
#   tailscale-awake.sh /Library/Tailscaled/tailscale /var/db/tailscaled/tailscaled.socket verdict
TAILSCALE_PATH="$1"
SOCKET="$2"

# Prints `root` when a tailnet policy rule lets a device log in as root, `safe`
# when none does, and `unknown` when the policy cannot be read. A rule allows
# root when its `sshUsers` maps `root`, or `*` with no `root` key, to a non
# empty user. `debug netmap` prints an internal shape Tailscale may change, so
# a shape it cannot read is `unknown`. The system `jq`, a root daemon never
# runs a `Homebrew` file.
# Usage:
#   ssh_verdict
ssh_verdict() {
    local verdict
    verdict=$("$TAILSCALE_PATH" --socket="$SOCKET" debug netmap 2>/dev/null | /usr/bin/jq -r '
        .SSHPolicy.rules as $rules
        | if ($rules | type) != "array" or any($rules[]; (.sshUsers | type) != "object") then "unknown"
        elif any($rules[].sshUsers; (.root // .["*"] // "") != "") then "root"
        else "safe" end' 2>/dev/null)
    echo "${verdict:-unknown}"
}

# `settings/tailscale.sh` asks for the verdict before it keeps SSH on, so the rule lives in one place.
if [ "$3" = "verdict" ]; then
    ssh_verdict
    exit 0
fi

while true; do
    # Only a rule that allows root turns SSH off. A policy it cannot read, as
    # during a reconnect, leaves SSH as it is, so a network change never locks
    # the phone out. Rerunning `settings/tailscale.sh` turns it back on.
    if [ "$(ssh_verdict)" = "root" ]; then
        "$TAILSCALE_PATH" --socket="$SOCKET" set --ssh=false
    fi
    if "$TAILSCALE_PATH" --socket="$SOCKET" status --json 2>/dev/null | grep -q '"BackendState": *"Running"'; then
        # Holds the assertion for two minutes, then checks again, so it ends soon after a disconnect.
        /usr/bin/caffeinate -s -t 120
    else
        sleep 60
    fi
done
