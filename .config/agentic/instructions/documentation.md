# Documentation

## Documents

- Code comments and documentation comments say why, not what. They hold intent, architecture and business logic: why this way, what was rejected, what it must never do.
- A comment is one of four kinds. Never write the first three, and in code the task touches, handle each as listed:
  - Tautology, retells the code: delete it.
  - Stale, describes code that no longer exists: delete it.
  - Excuse, defends a hack, "workaround", "temporary", "not ideal but": fix the code, or raise a flag or an issue when it cannot be fixed now, never a comment.
  - Decision record, a non-obvious decision: keep it, move it to the project's ADR folder only when one exists.
- A business claim carries a status and a date. Say whether it is verified in code, naming the code, stated by the business, naming the task, or open. Stated and open claims get a last verified date so someone can re-check them. This applies to business rules only, not to every sentence.
- Documents are for humans. Short, readable, no fluff, if we cannot understand it, that is a bug. Cut before adding.
- No `**bold**` in a file an agent reads, instructions, skills, agents, `AGENTS.md`, `CLAUDE.md` and READMEs. It costs tokens on every load and an agent reads the line the same without it. Bold stays only inside a template of output a skill defines, such as a PR body or a review report.
- Markdown documents also say what the code does and where it lives, just enough that an agent or a colleague finds it before searching.

## Tests

Test rules live in the `test-quality` skill.

## Commits and PRs

- The PR description carries the detail that would otherwise be lost, short, never a document.
- Commit messages stay single-line per `versioning.md`, so extra detail goes in the PR description, not a commit body.

## Code

- Less code, same behavior. Flag duplication, and DRY it only inside code the task already touches, per `standards.md` Simplicity.
- Keep refactors separate from features.
