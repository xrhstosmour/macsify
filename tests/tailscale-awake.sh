#!/bin/bash

# Checks `ssh_verdict` in `settings/tailscale-awake.sh`: a rule that allows root or
# uid 0 is `root`, a rule with no browser sign-in or open to any device is `open`,
# a shape it cannot read is `unknown`, and today's `check` rule with the phone's
# passed sign-in stays `safe`, so the awake daemon never locks the phone out.
# `tailscale` is stubbed, nothing reaches a real tailnet.

set -e

TESTS_SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
AWAKE_SCRIPT="$TESTS_SCRIPT_DIRECTORY/../settings/tailscale-awake.sh"

if [ ! -x /usr/bin/jq ]; then
  echo "SKIP: Tailscale verdict, the script needs /usr/bin/jq"
  exit 0
fi

TEST_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$TEST_DIRECTORY"' EXIT

failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

# Stub `tailscale` that prints the netmap in `NETMAP` for `debug netmap`.
cat >"$TEST_DIRECTORY/tailscale" <<'STUB'
#!/bin/bash
printf '%s' "$NETMAP"
STUB
chmod +x "$TEST_DIRECTORY/tailscale"

# Asserts the verdict for one netmap.
# Usage:
#   expect_verdict <verdict> <description> <netmap>
expect_verdict() {
  local verdict
  verdict=$(NETMAP="$3" bash "$AWAKE_SCRIPT" "$TEST_DIRECTORY/tailscale" "$TEST_DIRECTORY/socket" verdict)
  [ "$verdict" = "$1" ] || fail "$2: want $1, got $verdict"
}

NONROOT='{"*": "=", "0": "", "root": ""}'
CHECK='{"action": {"holdAndDelegate": "https://example.com/check"}, "principals": [{"nodeIP": "100.64.0.1"}, {"nodeIP": "100.64.0.2"}], "sshUsers": '"$NONROOT"'}'
PASSED='{"action": {"accept": true, "allowAgentForwarding": true}, "ruleExpires": "2026-12-03T20:24:11Z", "principals": [{"nodeIP": "100.64.0.2"}], "sshUsers": '"$NONROOT"'}'

expect_verdict safe "a check rule with a passed sign-in" '{"SSHPolicy": {"rules": ['"$PASSED"', '"$CHECK"']}}'
expect_verdict safe "a check rule alone" '{"SSHPolicy": {"rules": ['"$CHECK"']}}'
expect_verdict safe "a check rule for one login" '{"SSHPolicy": {"rules": [{"action": {"holdAndDelegate": "https://example.com/check"}, "principals": [{"nodeIP": "100.64.0.1"}], "sshUsers": {"user": "user"}}]}}'
expect_verdict safe "no rules" '{"SSHPolicy": {"rules": []}}'

expect_verdict root "root mapped to a user" '{"SSHPolicy": {"rules": [{"action": {"holdAndDelegate": "https://example.com/check"}, "principals": [{"nodeIP": "100.64.0.1"}], "sshUsers": {"*": "=", "root": "root"}}]}}'
expect_verdict root "every user with no root key" '{"SSHPolicy": {"rules": [{"action": {"holdAndDelegate": "https://example.com/check"}, "principals": [{"nodeIP": "100.64.0.1"}], "sshUsers": {"*": "="}}]}}'
expect_verdict root "uid 0 mapped to a user" '{"SSHPolicy": {"rules": [{"action": {"holdAndDelegate": "https://example.com/check"}, "principals": [{"nodeIP": "100.64.0.1"}], "sshUsers": {"*": "=", "0": "=", "root": ""}}]}}'

expect_verdict open "an accept rule with no expiry" '{"SSHPolicy": {"rules": [{"action": {"accept": true}, "principals": [{"nodeIP": "100.64.0.1"}], "sshUsers": '"$NONROOT"'}]}}'
expect_verdict open "a check rule open to any device" '{"SSHPolicy": {"rules": [{"action": {"holdAndDelegate": "https://example.com/check"}, "principals": [{"any": true}], "sshUsers": '"$NONROOT"'}]}}'

expect_verdict unknown "no netmap" ''
expect_verdict unknown "no SSH policy" '{}'
expect_verdict unknown "a rule with no action" '{"SSHPolicy": {"rules": [{"principals": [{"nodeIP": "100.64.0.1"}], "sshUsers": '"$NONROOT"'}]}}'
expect_verdict unknown "a rule with no principals" '{"SSHPolicy": {"rules": [{"action": {"accept": true}, "sshUsers": '"$NONROOT"'}]}}'

if [ "$failures" -gt 0 ]; then
  exit 1
fi

echo "PASS: Tailscale verdict"
