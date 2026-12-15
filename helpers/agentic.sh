#!/bin/bash

# Steps of `setup/agentic.sh` that change installed files from a list, kept here
# so `tests/agentic.sh` can run them against a temporary directory. Needs
# `helpers/logs.sh` sourced first.

# Removes the skills listed, personal only or retired, from the installed copy, together
# with the command of the same name that invokes each skill. A CRLF line ending
# or stray spaces around a name are ignored. A line with a path separator or a
# leading dot is skipped, it could name something outside `skills/`.
# Usage:
#   remove_listed_skills <agentic directory> <skills file>
remove_listed_skills() {
  local agentic_directory="$1" skills_file="$2" skill
  while IFS= read -r skill || [ -n "$skill" ]; do
    skill="${skill%$'\r'}"
    skill="${skill#"${skill%%[![:space:]]*}"}"
    skill="${skill%"${skill##*[![:space:]]}"}"
    [[ -z "$skill" || "$skill" =~ ^# || "$skill" == */* || "$skill" == .* ]] && continue
    if [ -d "$agentic_directory/skills/$skill" ]; then
      log_info "Removing skill '${skill}'..."
      rm -rf "${agentic_directory:?}/skills/${skill:?}"
    fi
    rm -f "${agentic_directory:?}/commands/${skill:?}.md"
  done <"$skills_file"
}

# Removes an installed script the source no longer has, a renamed or removed one
# would stay runnable without the checks of its successor.
# Usage:
#   remove_stale_scripts <source directory> <installed directory>
remove_stale_scripts() {
  local source_directory="$1" installed_directory="$2" installed_script
  for installed_script in "$installed_directory/"*.sh; do
    [ -e "$installed_script" ] || continue
    if [ ! -e "$source_directory/$(basename "$installed_script")" ]; then
      rm -f "$installed_script"
    fi
  done
}

# The green watcher was the resolve watcher, its cache holds the keys marked done
# and the claims that count the cycles of the day, moved so neither starts over.
# A cache of the new name already there wins, it is never overwritten.
# Usage:
#   move_green_watcher_cache <cache directory>
move_green_watcher_cache() {
  local cache_directory="$1"
  if [ -d "$cache_directory/resolve-github-prs-comments-watcher" ] && [ ! -e "$cache_directory/green-github-prs-watcher" ]; then
    mv "$cache_directory/resolve-github-prs-comments-watcher" "$cache_directory/green-github-prs-watcher"
  fi
}

# Sets the `agent` block of an `opencode.json` from `models.txt`, one entry per
# OpenCode agent with a model, plus `explore` and `compaction`. A merge with
# `jq`, so the template's formatting does not matter. Fails when the result has
# no leader model.
# Usage:
#   inject_opencode_agent_models <opencode.json> <models.txt> <agents directory>
inject_opencode_agent_models() {
  local configuration="$1" models_file="$2" agents_directory="$3"
  local agents='{}' agent_file agent model variant mode explore_model compaction_model temporary

  for agent_file in "$agents_directory"/*.md; do
    agent=$(basename "$agent_file" .md)
    case "$agent" in
      leader | architect | implementor | clarifier | tester | designer | reviewer) ;;
      *) continue ;;
    esac

    model=$(grep "^opencode:${agent}:model:" "$models_file" | cut -d: -f4-)
    variant=$(grep "^opencode:${agent}:variant:" "$models_file" | cut -d: -f4-)
    [ -z "$model" ] && continue

    mode="subagent"
    [ "$agent" = "leader" ] && mode="primary"

    agents=$(jq -c --arg agent "$agent" --arg mode "$mode" --arg model "$model" --arg variant "$variant" \
      '.[$agent] = {mode: $mode, model: $model} + (if $variant == "" or $variant == "-" then {} else {variant: $variant} end)' <<<"$agents")
  done

  explore_model=$(grep '^opencode:explore:model:' "$models_file" | cut -d: -f4-)
  compaction_model=$(grep '^opencode:compaction:model:' "$models_file" | cut -d: -f4-)
  agents=$(jq -c --arg explore "${explore_model:-opencode/big-pickle}" --arg compaction "${compaction_model:-opencode/big-pickle}" \
    '. + {explore: {mode: "subagent", model: $explore}, compaction: {mode: "primary", model: $compaction}}' <<<"$agents")

  temporary=$(mktemp)
  if ! jq --argjson agents "$agents" '.agent = $agents' "$configuration" >"$temporary"; then
    rm -f "$temporary"
    log_error "Could not inject agent models into ${configuration}"
    return 1
  fi
  mv "$temporary" "$configuration"

  if ! jq -e '.agent.leader.model' "$configuration" >/dev/null; then
    log_error "Injected agent models are missing or invalid in ${configuration}"
    return 1
  fi
}

# Prints the keys of an installed `Claude Code` settings file that belong to the
# machine, as a `JSON` object, `{}` when there are none or the file is missing
# or not `JSON`. `autoMode` holds this machine's trusted repositories,
# `skipDangerousModePermissionPrompt` is a per-machine acknowledgement and
# `model` is the person's last `/model` choice, which a rerun must not reset,
# so they are carried across the copy of the committed file. The committed
# `model` only seeds a new machine, changing it never reaches an installed one.
# Usage:
#   preserved_claude_settings <installed settings file>
preserved_claude_settings() {
  local file="$1" preserved=""
  if [ -f "$file" ] && command -v jq >/dev/null 2>&1; then
    preserved=$(jq -c '{autoMode, skipDangerousModePermissionPrompt, model} | with_entries(select(.value != null))' "$file" 2>/dev/null || true)
  fi
  [ -n "$preserved" ] || preserved="{}"
  printf '%s\n' "$preserved"
}

# Adds the preserved keys back to the settings file just copied over the
# installed one. A preserved key replaces the repository's value of the same
# key, the other repository keys stay.
# Usage:
#   restore_claude_settings <installed settings file> <preserved JSON>
restore_claude_settings() {
  local file="$1" preserved="$2" merged
  [ -n "$preserved" ] && [ "$preserved" != "{}" ] || return 0
  merged=$(mktemp)
  if jq --argjson keep "$preserved" '. + $keep' "$file" >"$merged"; then
    mv "$merged" "$file"
  else
    rm -f "$merged"
    log_warning "Could not restore ${preserved} in ${file}, add it back by hand."
  fi
}

# Adds this machine's own `deniedMcpServers` and `skillOverrides` to the
# settings file just copied, from the machine settings file,
# `~/.claude/machine-settings.json`, written by hand. Work servers and local
# skills load their tool names and descriptions on every turn, but their names
# can be a company name, so they stay on the machine. `skillOverrides` does not
# reach plugin or claude.ai org skills, those are turned off in claude.ai. Never put that file in the
# repository, `tests/claude-settings.sh` fails if it is tracked. Only these two
# keys are read, so the file can hide more but never loosen a committed rule, a
# committed skill override wins over the machine's. A missing file changes
# nothing, a broken one is reported and changes nothing.
# Usage:
#   merge_machine_claude_settings <installed settings file> <machine settings file>
merge_machine_claude_settings() {
  local file="$1" machine="$2" merged
  [ -f "$machine" ] || return 0
  merged=$(mktemp)
  if jq --slurpfile machine "$machine" '
    ($machine[0].deniedMcpServers // [] | unique) as $denied
    | ($machine[0].skillOverrides // {}) as $overrides
    | (if ($denied | length) == 0 then . else .deniedMcpServers = (.deniedMcpServers // []) + ($denied - (.deniedMcpServers // [])) end)
    | (if ($overrides | length) == 0 then . else .skillOverrides = $overrides + (.skillOverrides // {}) end)
  ' "$file" >"$merged"; then
    mv "$merged" "$file"
  else
    rm -f "$merged"
    log_warning "Could not merge ${machine} into ${file}, check both are valid JSON."
  fi
}

# Allows the committed read-only MCP tools under the MCP servers of this
# machine, appended to the settings file just copied. A rule names the server as
# the machine registered it, which differs per laptop and can be a company name,
# so the repository commits only the tool names and the rules are built here.
# Every tool is allowed only under a server whose `url` has a trusted host,
# whatever the machine named it, a server without a `url` gets none. The tools
# under `hosts` belong to a public host committed with them. The tools under
# `trusted` come from a private server, so its host stays on the machine, one per
# line in the trusted hosts file, `~/.claude/mcp-trusted-hosts`, written by hand.
# Never put that file in the repository, `.config/` or `claude/` included, git
# would track it and push the host, `tests/claude-settings.sh` fails if it does.
# Without the file the `trusted` tools stay prompted. Tools that return
# customer data, rows, log lines or events, are not listed and stay prompted.
# Only the servers in `~/.claude.json`, user-scope or added to one project, are
# covered, not a `.mcp.json`, plugin or claude.ai server, and a server added
# later stays prompted until setup runs again. A committed deny or ask still
# wins over these allows. A missing `~/.claude.json` or one without servers
# changes nothing, a broken input is reported and changes nothing.
# Usage:
#   allow_claude_mcp_read_tools <installed settings file> <read tools file> <~/.claude.json> <trusted hosts file>
allow_claude_mcp_read_tools() {
  local file="$1" tools="$2" state="$3" trusted_hosts="$4" merged
  [ -f "$state" ] || return 0
  [ -f "$trusted_hosts" ] || trusted_hosts=/dev/null
  merged=$(mktemp)
  if jq --slurpfile tools "$tools" --slurpfile state "$state" --rawfile trusted_hosts "$trusted_hosts" '
    (.permissions.allow // []) as $committed
    | [$trusted_hosts | split("\n")[] | gsub("^\\s+|\\s+$"; "") | ascii_downcase | select(. != "" and (startswith("#") | not))] as $trusted
    | [$state[0].mcpServers // {}, ($state[0].projects // {})[].mcpServers // {}] as $scopes
    | ([$scopes[] | to_entries[]
      | .key as $server
      | ((.value.url // "") | capture("^[A-Za-z][A-Za-z0-9+.-]*://(?<host>[^/:?#]+)").host // "" | ascii_downcase) as $host
      | select($host != "")
      | (if $trusted | index($host) then ($tools[0].trusted // [])[] else empty end), ($tools[0].hosts[$host] // [])[]
      | "mcp__\($server)__\(.)"] | unique) as $rules
    | if ($rules | length) == 0 then . else .permissions.allow = $committed + ($rules - $committed) end
  ' "$file" >"$merged"; then
    mv "$merged" "$file"
  else
    rm -f "$merged"
    log_warning "Could not allow the MCP read tools in ${file}, check ${file}, ${tools} and ${state} are valid JSON."
  fi
}

# Prints each plugin the settings file turns on that is not installed yet, one
# `plugin@marketplace` per line. An `enabledPlugins` entry never downloads a
# plugin, so a new machine has none of the committed ones until they are
# installed. A missing or broken installed list counts as nothing installed.
# Usage:
#   missing_claude_plugins <installed settings file> <installed_plugins.json>
missing_claude_plugins() {
  local file="$1" installed_file="$2" installed=""
  if [ -f "$installed_file" ]; then
    installed=$(jq -c '.plugins // {}' "$installed_file" 2>/dev/null || true)
  fi
  [ -n "$installed" ] || installed="{}"
  jq -r --argjson installed "$installed" '.enabledPlugins // {} | to_entries[] | select(.value == true and $installed[.key] == null) | .key' "$file"
}

# Removes a plugin the repository no longer commits from a machine set up while
# it did, with its marketplace and the configuration folder setup copied for it.
# The marketplace goes too, so pass only a plugin whose marketplace holds
# nothing else. Each `claude` call runs only while its piece is still listed, so
# a later run or a new machine calls none. Needs `run_with_timeout` from
# `setup/agentic.sh`.
# Usage:
#   retire_claude_plugin <plugins directory> <plugin@marketplace>
retire_claude_plugin() {
  local directory="$1" plugin="$2" marketplace="${2#*@}"
  if command -v claude &>/dev/null && jq -e --arg plugin "$plugin" '.plugins[$plugin]' "$directory/installed_plugins.json" &>/dev/null; then
    log_info "Uninstalling the retired Claude Code ${plugin} plugin..."
    run_with_timeout 60 claude plugin uninstall "$plugin" --scope user </dev/null || log_warning "Claude Code ${plugin} plugin uninstall failed, run 'claude plugin uninstall ${plugin}' by hand."
  fi
  if command -v claude &>/dev/null && jq -e --arg marketplace "$marketplace" '.[$marketplace]' "$directory/known_marketplaces.json" &>/dev/null; then
    run_with_timeout 60 claude plugin marketplace remove "$marketplace" </dev/null || log_warning "Claude Code ${marketplace} marketplace removal failed, run 'claude plugin marketplace remove ${marketplace}' by hand."
  fi
  rm -rf "${directory:?}/${plugin%@*}"
}

# Turns on a plugin in the settings file just copied over the installed one,
# for a plugin the committed file cannot list on every machine. The other
# `enabledPlugins` entries stay, a file that is not `JSON` is left alone.
# Usage:
#   enable_claude_plugin <installed settings file> <plugin@marketplace>
enable_claude_plugin() {
  local file="$1" plugin="$2" merged
  merged=$(mktemp)
  if jq --arg plugin "$plugin" '.enabledPlugins[$plugin] = true' "$file" >"$merged" 2>/dev/null; then
    mv "$merged" "$file"
  else
    rm -f "$merged"
    log_warning "Could not enable ${plugin} in ${file}, run /plugin install ${plugin} by hand."
  fi
}
