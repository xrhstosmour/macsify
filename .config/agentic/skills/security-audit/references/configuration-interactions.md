# Configuration interactions

Use when the target has many options, flags, environment variables, or layered configuration files, and two options that are each safe can together switch off a security check. Deployment overlays and chart defaults are in `cloud-and-deployment.md`.

## Discipline

- Start from the code, never from the option list. Find each security enforcement point, read its guard condition, and derive which options decide whether it runs.
- Classify an option by where it is read, never by its name. A `debug`, `compat`, or `legacy` option that sits in a guard condition is security-relevant.
- Each option must be valid on its own. A finding needs a combination where every option is accepted, the check is skipped, and an outsider then reaches the unchecked path.
- An option that an operator-only layer sets explicitly, and whose name or docs say it turns the check off, is intended behavior, not a finding, unless the docs or a startup log say the check is still on. A default or a shipped example value is never set on purpose.

## Classes

- Fallback downgrade: one option makes a stronger mechanism unavailable, and the code quietly falls back to a weaker one instead of refusing to start.
- Master switch shadowing: a global switch overrides a per-feature setting the operator believes is in force.
- Normalization override: one option changes how input is normalized, case, encoding, path, host, so a second option's allowlist or match no longer applies.
- Precedence override: the application's own loader resolves the same setting from file, environment, flag, and default in an order that lets a lower-trust layer win.
- Split enforcement: two components read the same setting at different times or from different sources, so one enforces and the other does not.

## Moves

- Build a table of enforcement points: the guard condition, the options it reads, and where each option's value comes from.
- For each guard, list the option values that make it false, then check whether that combination passes configuration validation and starts.
- Compare each option's documented meaning with the guards that read it, a gap is where the operator's belief and the code differ.

## Validation

1. Name the options and values, the enforcement point skipped, and the outsider input that then crosses the boundary.
2. Confirm configuration validation accepts the combination, a load-time rejection ends the candidate.
3. Fix: reject the inconsistent combination when configuration loads, or make the enforcement point fail closed, plus a test that the combination is refused.
