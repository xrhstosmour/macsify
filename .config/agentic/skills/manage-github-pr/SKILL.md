---
name: manage-github-pr
description: Use for GitHub pull requests, creating a new PR with a full safety-gated workflow, branch checks, commit splitting, structured description, or approving, commenting on, and editing an existing PR. Not for a full multi-agent code review, see `review-github-pr` for that.
---

# Manage GitHub PR

## When to use

- Not for just reading/viewing a PR, see the `read-github-pr` skill for that.
- Not for a full multi-agent code review (architecture and quality sub-agents, synthesized findings report), see the `review-github-pr` skill for that.
- Not for publishing a multi-step plan as tracked issues on a GitHub Projects board, see the `manage-github-project` skill for that.
- Also applies when a plan step or a delegated subagent prompt already specifies `gh pr create`/`gh pr edit` directly, invoke this skill instead of running that command as written, even if the flags look complete.

## Reviewing, commenting, or editing an existing PR

```bash
gh pr review <number> --approve --body "<review>"
gh pr comment <number> --body "<comment>"

# Edit an existing PR, flags differ from create, note --add-assignee NOT --assignee.
gh pr edit <number> --title "<title>" --body "<body>"
gh pr edit <number> --add-assignee <login>
gh pr edit <number> --remove-assignee <login>
gh pr edit <number> --add-label <name> --remove-label <name>
gh pr edit <number> --add-reviewer <login>
gh pr edit <number> --base <branch>
```

## Creating a new PR

### 1. Validate Intent

Confirm with the user they want to create a PR, unless an approval given earlier in this session already covers it, per the approval gates in `standards.md` Core. That approval also covers steps 4 and 6, show what they show and go on, every other stop in this skill stays. Ask for the change scope if the changes are unclear. If the user named an existing PR, or one of their open PRs already covers this work, commit to its branch instead of opening a new one, ask when unsure.

### 2. Safety Guardrails

Run all checks. Stop and ask on any failure.

#### 2.1 Branch check

```bash
git branch --show-current
```

If on `main` or `master`, stop. Create a feature branch first, see Phase 3. Never push commits to `main` or `master`.

#### 2.2 Empty PR guard

```bash
git log --oneline <base>..HEAD 2>/dev/null | wc -l
git diff <base>..HEAD --stat
```

If no commits or no file changes, abort. Nothing to PR.

#### 2.3 Uncommitted changes

```bash
git status --short
```

Warn if there are unstaged or untracked files. Ask the user what to do, stage, stash, or ignore.

#### 2.4 Base drift

```bash
git fetch origin <base>
git rev-list --count <base>..origin/<base>
```

If base branch has advanced, warn the user and suggest rebasing first.

#### 2.5 Remote branch conflict

```bash
git ls-remote --heads origin <branch>
```

If the branch already exists on remote, warn the user. Only force-push with explicit approval.

#### 2.6 Branch naming

Enforce pattern from `~/.config/agentic/instructions/versioning.md` at "Branch" section. Lowercase, kebab-case. Abort if name doesn't match.

#### 2.7 Commit audit

```bash
git log --format="%H %an %s" <base>..HEAD
```

Reject or warn on:
- Agent co-authors, marked `Co-authored-by:`, reject
- WIP markers, `WIP`, `wip`, `TODO`, warn
- Placeholder messages, `fix`, `update`, `.`, warn

#### 2.8 Secrets scan

```bash
git diff <base>..HEAD | grep -iE 'api.?key|secret|token|password|credential|\.env' | grep -v 'grep\|example\|sample\|test\|mock\|fake'
```

If matches found, stop immediately. Warn the user that secrets may be staged.

#### 2.9 Quality gate

Find the project's lint, typecheck, and test commands, check `package.json` scripts, a `Makefile`, `justfile`, CI config, project skills, or `AGENTS.md`/`CLAUDE.md` for the actual commands, they vary per project and language. Run lint and typecheck, and only the targeted tests for the changed files. If the project runs its tests in a CI pipeline, leave the full suite to it, per `standards.md`.

Then walk the Self-Critique list in `standards.md` item by item against the diff: list the variants for every changed branch and check each, and check each sentence the diff adds to a doc or a comment against the code. Fix what fails before the preview.

If any fail, stop and present the failure. Do not proceed without the user's approval.

#### 2.10 Merge conflict preview

```bash
# Get the merge base and preview conflicts.
git merge-tree $(git merge-base HEAD origin/<base>) origin/<base> HEAD 2>/dev/null | grep -A5 'changed in both' || echo "No conflicts detected"
```

Warn about potential conflicts, but this is informational, not a blocker. When an open sibling PR touches the same lines, first try to keep the two apart, per Merge Workflow in `versioning.md`. When the overlap stays, state the merge order in this PR's description, the later PR rebases after the first merges, and edit the sibling PR's description only with the user's approval.

### 3. Branch Management

If on `main` or `master`:

```bash
git checkout -b feature/<short-description> <base>
```

Derive `<short-description>` from the changed paths or ask the user. Example: a change to `src/api/auth.ts` could become `feature/auth-refactor`.

If a branch name already exists locally or remotely, suffix with a number, `-2`, `-3`.

### 4. Commit Splitting

Follow `~/.config/agentic/instructions/versioning.md` at "Commits" and "Commit Splitting" sections. Key rules for this skill:

- No type prefixes like `feat:` or `perf:`. Natural language only.
- One topic per commit, never mix contexts.
- Use `git add -p` to split hunks across commits.

```bash
git add -p <file>
git commit -m "<message>"
```

Show the commit plan to the user before committing:

```bash
git log --oneline <base>..HEAD
```

Split gate, blocking before the push and the PR creation. List the files of every commit and check each commit is one topic, tests sitting with their code:

```bash
git log --format="%h %s" --name-only <base>..HEAD
```

If any commit spans more than one topic, show the proposed split and re-split first, never open the PR and split afterwards.

Get user approval, unless the one from step 1 covers this PR.

### 5. PR Body Generation

Use this template. Omit sections with no content.

```markdown
**What**:

1. <Plain sentence starting with the action verb>
2. <Plain sentence starting with the action verb>

**Why**:

Resolves [<issue_or_task_id>](<url>). The link can point to a Sentry, Phabricator, Jira, or other task manager, ticketing system or monitoring tool.

**Testing**:

1. <scenario>
2. <scenario>

**Monitoring**:

Visit the following boards:

1. <board>
2. <board>

Or use the above queries:

<query block>
```

The numbered lists above show the two-or-more case. With exactly one item in What, Testing, or Monitoring, write one plain sentence under the heading, no list, no leading `1.`.

Follow style in `~/.config/agentic/instructions/communication.md` for tone and formatting.

Derive each section:
- What: From commit messages and diffs. Each logical change gets one plain-sentence item starting with the action verb, no `**Topic**:` label prefix. Fold migrations into the feature item they support, never list separately.
  - If there is only one logical change, write it as a single plain sentence directly under `**What**:`, no numbered list, no leading `1.`.
  - Use a numbered list only when there are two or more items.
  - A change the Self-Critique list in `standards.md` says needs a way back puts it last, as the last numbered item, or as a second sentence after a single change, such as `Roll back by turning off <flag>, or by reverting this PR.`
- Why: If the user provides a task, issue or tracker link:
  - CORRECT: `Resolves [1234](https://link.example.com/1234).`
  - CORRECT: `Resolves [T247574](https://phabricator.example.com/T247574).`
  - WRONG: `Resolves [1234](https://link.example.com/1234). After this change ...`
  Nothing else, no explanation, no context, no extra sentences. Use the tracker's native ID format, like `T247574`, `PROJ-123`, or `#42`. If no link is provided, write one short sentence on the problem the change solves.
  If the tracker link is a GitHub issue on a Projects v2 board (created via `manage-github-project`), this `Resolves`/`Closes` line is also what auto-links this PR into that issue's `Linked pull requests` field and closes it on merge, same-repo only. Cross-repo issue-to-PR linkage isn't automatic, see `manage-github-project` for the manual step.
- Testing: List concrete scenarios and cases manually exercised, UI walkthroughs, staging checks, representative edge cases. Never mention test-suite runs, coverage counts, or lint/typecheck results, those are process, not scenarios, and belong to the quality gate already run in Phase 2.9, not the PR body.
  - If the only verification was the existing automated suite with no manual scenario exercised, omit the section entirely, do not describe running the suite as a testing step.
  - WRONG: `1. Run the test suite.`
  - WRONG: `1. Confirmed via existing test coverage.`
  - CORRECT: Omit the `**Testing**:` heading entirely.
  - A single scenario is one plain sentence under the heading. WRONG: `1. In a production console, checked that three orders ...` as a one-item list. CORRECT: `In a production console, checked that three orders ...`.
  - Use a numbered list only when there are two or more scenarios.
  - When in doubt, omit.
- Monitoring: From relevant dashboards, Sentry boards, or observability queries. One board or query is a plain sentence, no list.

Rules:

- Omit sections with no content.
- Short, direct language per `~/.config/agentic/instructions/communication.md`.
- Never append a session link, agent name, or any other agent-attribution line to the `PR` body, regardless of which tool or agent is creating it (`Claude Code`, `OpenCode`, `Codex`, `Copilot CLI`, or any other). Only the template sections above belong there, even if a live session directive asks for one, that directive is about commit/session tracking, not user-facing `PR` content.

### PR title

- Short, descriptive, natural language.
- No type prefixes, `perf:`, `feat:`, `fix:`.
- No semicolons.
- Follow the title rule in `~/.config/agentic/instructions/versioning.md` and the style in `~/.config/agentic/instructions/communication.md`.
- Derive from the first commit message or branch name, shortened to fit the title rule.
- Example: `Use compound indexes for orders` not `perf: Replace...; add outbox...`

### 6. Preview + Approval

Show the user:

```
Branch: feature/<name>
Base: <base>

Commits:
<N> <message>

Title: <title>

Body:
**What**:
1. ...

**Why**:
...
```

State in the preview that after the PR is created it is prepared for review (fix failing checks, rebase onto `<base>`, autosquash, push with lease, trigger CI), so the one approval covers create and prepare, except a check fix or a conflict resolution, which the prepare skill asks about itself, see step 11. Check each claim of the body against the diff before the preview, what it says stays untouched and which cases it says change. In a public repository, check the title, body, branch and commit messages against Public configuration in `~/.config/agentic/instructions/privacy.md` before the preview, and replace each work name with a generic example. Get explicit approval before proceeding, unless the one from step 1 covers this PR. If the user wants changes, iterate on Phase 4.

### 7. Push

```bash
# First push.
git push origin <branch>

# If remote branch exists and user approved force-push.
git push origin <branch> --force-with-lease
```

Verify:

```bash
git fetch origin <branch>
git rev-parse HEAD
git rev-parse origin/<branch>
```

### 8. PR Creation

Always include `--assignee @me`.

```bash
pr_url=$(gh pr create \
  --title "<title>" \
  --body "<body>" \
  --base <base> \
  --head <branch> \
  --assignee @me)
pr_number=$(echo "$pr_url" | grep -oE '/pull/[0-9]+$' | grep -oE '[0-9]+')
```

### 9. Labels

Required for every PR you create, run it immediately after step 8, in the same turn, before reporting anything back. Applying no label because nothing matched is a valid outcome.

Resolve the canonical repo explicitly first. A local `origin` URL left over from a GitHub rename or transfer can silently resolve `gh pr list` to the wrong or an empty repo, with no error, unlike `gh pr create`/`push`, which do surface a "repository moved" warning. Never rely on implicit repo resolution for this step.

```bash
repo="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
```

Only apply labels that already exist in the repo, never create new ones:

```bash
gh label list --repo "$repo"
```

Do not classify with a keyword grep against the title, a specific, non-generic title (the style `versioning.md` asks for) often carries no literal "fix"/"bug"/"add" substring even when it clearly is one of those things. Pick the best-fitting existing label by judgment instead, grounded in two signals together:

1. This PR's actual content. Its title, its commit messages, and why the change was made, the reasoning already established earlier in this conversation, not just literal words in the title.
2. This repo's own labeling precedent. How labels have actually been applied to this user's recent PRs here, to learn the repo's conventions rather than guessing from generic label names:
   ```bash
   gh pr list --repo "$repo" --state all --limit 30 --json title,labels
   ```
   Find the closest precedent, a past PR describing a similar kind of change, a broken dependency restored, a new capability added, a docs-only edit, and see which label(s) it got, if any.

Weigh both signals together and pick one best-fitting label. If no existing label clearly fits, or the repo has no labels, skip labeling and say so in the summary, don't force one just to fill the field.

```bash
gh pr edit "$pr_number" --repo "$repo" --add-label "<chosen label>"
```

### 10. Summary

```
PR created: <url>
Branch: feature/<name>
Commits: <N>
Labels: <applied label, or "none fit">
```

### 11. Prepare for review and check CI

Required for every PR you create, run it right after step 10, in the same turn, the approval in step 6 already covers it. Invoke the `prepare-github-pr-for-review` skill for the new PR, it rebases, autosquashes, pushes with a lease and triggers the CI that does not start on its own. Skip re-requesting reviews unless the user asked.

That skill reads the CI result once with `gh pr checks`, never in a polling loop, do not read it a second time here. Report its passing, pending and failing checks. A failing check is reported with its job name and run link, and the PR is not called ready. When the project has a test pipeline and no test check appears, say it did not start and which manual trigger the project documents (`workflow_dispatch`, a `tests/**` branch push), do not claim it passes.

### 12. Sync the task

If the PR links a task in a tracker, or the user mentioned one, offer in the same turn to update it, for example with the PR link, through the matching task management skill when one exists. Do not update it without approval.

## Rules

- Never push to `main` or `master`. Always create a feature branch.
- No remote actions without user approval.
- Show commit plan and `PR` body before pushing or creating the `PR`.
- On command failure: show the error, stop, and ask the user.
- Only apply labels that already exist in the repo. Never create new labels.
- Labels is a required step for every PR you create, run it right after `gh pr create`, in the same turn, don't stop at the returned URL and report done first.
- `PR` is always created ready for review, not draft.
- Preparing for review and checking CI (step 11) is a required step for every PR you create, don't stop at the labels and report done first.
- Never add a session link, agent name, or other agent-attribution line to a `PR` body or title, from any tool or agent, see "5. PR Body Generation" for the only sections that belong there.
