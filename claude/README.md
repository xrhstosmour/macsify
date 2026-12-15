# Claude Code

Global `Claude Code` configuration, copied to `~/.claude/` by `setup/agentic.sh`, file by file, so this README stays here.

| Path | Purpose |
| ---- | ------- |
| `settings.json` | Global settings, merged with the machine's own keys, see below |
| `keybindings.json` | Key bindings |
| `agents/explore.md` | Override of the built-in `Explore` subagent, model injected from `.config/agentic/models.txt` |
| `mcp-read-tools.json` | Read-only MCP tools allowed without a prompt |

## Read-only MCP tools

After the copy, `setup/agentic.sh` allows the tools of `mcp-read-tools.json` under the MCP servers in that machine's `~/.claude.json`. Each tool is allowed only on a server whose `url` has a trusted host, a public host committed under `hosts`, or a private one listed by hand in `~/.claude/mcp-trusted-hosts`. That file never goes in the repository, since server names and private hosts differ per laptop and stay out of it.

## Plugins

`setup/agentic.sh` installs each plugin `settings.json` turns on that is not installed yet, since an `enabledPlugins` entry never downloads one.
On the personal profile only, it installs Apple's `xcode` plugin with `claude plugin install --yes` and enables it again after each copy, since it links from the installed Xcode. Allowing external agents in Xcode's Intelligence settings stays a manual step.

## Status line

`statusLine` runs `.config/agentic/hooks/statusline.sh`, which prints the branch, the session name, the model and effort, context, and the 5h and 7d rate limits from the JSON Claude Code sends, with only `jq` and `git`. It caches the session name in `TMPDIR` and reads only the transcript bytes added since its last run, transcripts reach gigabytes. It replaced the `claude-hud` plugin on 2026-12-15, and `setup/agentic.sh` uninstalls that plugin where it is still installed.

## Code Mode

Off since 2026-12-04. On Claude Code 2.1.332, a subagent that bans `REPL`, started from a Code Mode session, gets every MCP tool schema inline, about 360K tokens before its first turn, and fails on autocompaction. Without Code Mode it starts at about 30K. Before turning it back on with `CLAUDE_CODE_EXPERIMENTAL_CODE_MODE` in `env` of `settings.json`, check that a subagent's first turn stays small on that release.

- Remote Control does not work inside Code Mode, which is why `remoteControlAtStartup` is off.
- The subagents keep their `REPL` ban, since code in a subagent could reach a banned tool past it. Lift it, `Explore` first, only after a banned call from code is refused.

## `Explore` override

`agents/explore.md` copies the built-in `Explore` `disallowedTools` and `omitClaudeMd`, which needs Claude Code 2.1.271 or later, re-check both against the built-in on each Claude Code upgrade. Its `REPL` ban is ours, see Code Mode.
Since it skips the global instructions, its Rules carry the shell safety and privacy rules from `.config/agentic/instructions/security.md` and `privacy.md`, and the `rg` search rule from `standards.md` Context Management, change them together.
