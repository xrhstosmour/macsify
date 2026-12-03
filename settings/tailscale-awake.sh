#!/bin/bash

# Keeps the Mac from sleeping while Tailscale is connected and it is plugged in,
# since a sleeping Mac answers no Tailscale SSH login. On battery it sleeps as
# usual, so it never runs flat. The display still sleeps and the screen still
# locks. Run as root by the `com.local.TailscaleAwake` launch daemon that
# `settings/tailscale.sh` installs, since only root reaches the socket.
# It also turns Tailscale SSH off once a tailnet policy rule allows root, skips
# the browser sign-in, or lets any device in, so a policy changed after
# `settings/tailscale.sh` ran is caught within minutes.
# Usage:
#   tailscale-awake.sh /Library/Tailscaled/tailscale /var/db/tailscaled/tailscaled.socket
#   tailscale-awake.sh /Library/Tailscaled/tailscale /var/db/tailscaled/tailscaled.socket verdict
TAILSCALE_PATH="$1"
SOCKET="$2"

# Prints `root` when a tailnet policy rule lets a device log in as root, `open`
# when a rule lets a device in without the browser sign-in of a `check` rule or
# lets any device in, `safe` when none does, and `unknown` when the policy
# cannot be read. A rule allows root when its `sshUsers` maps `root`, or `*`
# with no `root` key, or uid `0`, to a non empty user. A passed `check` shows
# up as an `accept` rule with a `ruleExpires` time, an `accept` rule without one
# is a policy rule with no sign-in, so only that one is `open`, never the phone's
# own sign-in. `debug netmap` prints an internal shape Tailscale may change, so
# a shape it cannot read is `unknown`. The system `jq`, a root daemon never
# runs a `Homebrew` file.
# Usage:
#   ssh_verdict
ssh_verdict() {
    local verdict
    verdict=$("$TAILSCALE_PATH" --socket="$SOCKET" debug netmap 2>/dev/null | /usr/bin/jq -r '
        .SSHPolicy.rules as $rules
        | if ($rules | type) != "array"
            or any($rules[]; (.sshUsers | type) != "object" or (.action | type) != "object" or (.principals | type) != "array")
          then "unknown"
        elif any($rules[].sshUsers; (.root // .["*"] // "") != "" or (.["0"] // "") != "") then "root"
        elif any($rules[]; (.action.accept == true and .ruleExpires == null) or any(.principals[]; .any == true)) then "open"
        else "safe" end' 2>/dev/null)
    echo "${verdict:-unknown}"
}

# `settings/tailscale.sh` asks for the verdict before it keeps SSH on, so the rule lives in one place.
if [ "$3" = "verdict" ]; then
    ssh_verdict
    exit 0
fi

while true; do
    # Only a rule that allows root, skips the sign-in or lets any device in turns
    # SSH off. A policy it cannot read, as during a reconnect, leaves SSH as it
    # is, so a network change never locks the phone out. Rerunning
    # `settings/tailscale.sh` turns it back on.
    verdict=$(ssh_verdict)
    if [ "$verdict" = "root" ] || [ "$verdict" = "open" ]; then
        "$TAILSCALE_PATH" --socket="$SOCKET" set --ssh=false
    fi
    if "$TAILSCALE_PATH" --socket="$SOCKET" status --json 2>/dev/null | grep -q '"BackendState": *"Running"'; then
        # Holds the assertion for two minutes, then checks again, so it ends soon after a disconnect.
        /usr/bin/caffeinate -s -t 120
    else
        sleep 60
    fi
done
