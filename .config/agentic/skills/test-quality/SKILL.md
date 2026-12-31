---
name: test-quality
description: Test junk patterns and test authoring rules. Use when writing, reviewing, or flagging tests.
---

# Test Quality

## Test Junk Patterns

Before writing or flagging a test, check these, a match means rewrite or drop it when authoring, flag it when reviewing:

- Assertion-free: asserts nothing meaningful.
- Duplicate: another test covers the same contract on the same input, including one test repeated with different variable names instead of a table-driven case.
- Implementation-coupled: asserts internals or private state instead of the public interface, a behavior-preserving refactor would break it.
- Self-fulfilling mock: the mock implements the behavior the test asserts.
- Unreal mock: it returns a shape, a status or an error production never returns. Take it from the real type, the schema or a recorded response with fake data.
- Needs a fake seam: only passes because of a production-only export, flag, or hook no real caller needs. Test the real boundary.
- Trivial wiring: source or import greps, getter and setter round-trips with no logic.
- Wrong-reason pass: a negative-control or error test that would also pass for an unrelated failure.
- Overpromising name: claims more than the assertions check.
- Outcome-blind: passes whether or not the change under test happened, such as a matcher that accepts both the old and the new value.

Test authoring rules, on top of the patterns above:

- A test with several assertions groups them with the framework's multiple-failure feature.
- Every new branch of production code has a test that reaches it.
- Tests are the source of truth for behavior, someone describing a scenario should be able to read the test names and tell whether it is covered or a blind spot. Names and descriptions use plain business words, not method or class names.
- Cover scenarios, branches, and complications, not lines, line coverage is automatic and proves little.
- Integration first, unit second. A few large scenarios for the big picture, then small tests for what they do not reach.
- A neighbouring test that matches a junk pattern is not a model, take only its setup and naming, and flag it. One bad test gets copied into every new one.
- A parser, a serializer, a money or date calculation, or anything that must survive a round trip also gets a property test, a rule that holds for every generated input, when the project already has a library for it. Without one, use a table of edge cases and never add the dependency unasked.

Don't flag a test just for looking similar, verify it protects a distinct contract first. A bug regression test must fail on the pre-fix code for the intended reason and pass after the fix, the author checks this, it is not verifiable from a diff, do not flag it in review.

## Mutation Check

Required for the regression spec of a bug fix, it must come out PROVEN before the push. Also required for a new check, a lint rule, a guard test, a CI step or a validator script that forbids something, a check that never failed proves nothing by passing. Otherwise optional, run it when a test's value is in doubt. Break only the production code the test covers, or for a check plant one violation it must catch, in a scratch worktree per the Worktrees rule in `versioning.md`, never the user's checkout, run that single test or check, then remove the worktree. Label each test:

- PROVEN: it fails for the intended reason.
- VACUOUS: it still passes, treat it as a junk test.
- INCONCLUSIVE: it fails for an unrelated reason, or the covered code cannot be isolated.

## Pruning

Only when the user asks to trim a suite, or from step 4 of the `github-ci-audit` skill, never as a side effect of another task. List each candidate with its junk pattern and the test that still covers its contract, or say nothing covers it, then delete only what the user approves, in a commit of its own. A test that never failed is not junk for that reason alone, run the Mutation Check on it first. Never candidates: security tests, and tests of login, permissions, payments, migrations or data writes.
