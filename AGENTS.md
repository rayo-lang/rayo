## Project rules

- **Code is its own source of truth.** Comments, names and tests stand alone: state the reason itself, in place. Never reference artifacts from code — issues, PRs, specs, ADRs, plans, review findings.
- **Test-driven.** Every behaviour change runs red-green-refactor: write the test first and watch it go red for the right reason, write the least code that turns it green, then refactor while it stays green. Load the `tdd` skill before writing code.
- **Running tests locally.** Use `python3 scripts/run_affected_tests.py` instead of invoking `swift test` directly. Run only the tests affected by the current change, including dependent targets. Skip Swift tests for documentation-only edits.
- **Keep the scope narrow.** The runner defaults to the whole branch, and any edit to `Package.swift` selects every suite. If that would pull in unrelated tests, use `--changed-paths <file>` with a JSON array of repository-relative source and test paths for the affected targets. For a localised manifest edit, include paths from each target whose dependencies changed. Reserve a full local run for changes that genuinely affect every target or an explicit request.
- **Writing or reviewing code.** Load `code-style` first for file layout and function sections, `system-design` for architecture and interfaces, and `code-comments` for names and wording. Load `modern-swift` before working on Swift. Review whole functions around changed lines. Follow the [module audit guide](docs/agents/audits.md) to check layout and review ownership.
- **Compiler changes.** Use [Compiler stages](docs/agents/compiler-stages.md) to find the stage responsible for each decision.
- **Test scope.** Use tests for behavior.
- **Optimization waits for Rayo 1.0**, once all its parts are in place, since a cost measured or tuned earlier is one of a compiler still being built. Until then, choose the design that is right and clear, and run no benchmarks: no change, review, acceptance criterion or release asks for one.
- **Reviews.** Tell a reviewer what to review, and nothing else.
- **No wall time.** No test, script or CI step may measure or limit wall time to decide its result, since that makes the result depend on how fast or busy the machine is. Wait for an event, such as a process's end or the end of a pipe, in place of sleeping or polling. To show that work doesn't grow with an input, give it an input too large to walk, or compare what it produces for two sizes. To compare costs, count instructions. Two limits stay: one on a network transfer, whose stall nothing else can show, and a CI job's `timeout-minutes`, which only ends a job that hangs and is set far above what a healthy run takes.
- **Existing style violations.** If a file, type or function you need to change already breaks a style rule, tidy it in a separate refactor pull request and base the change on that branch.
- **Branches, commits and pull requests.** Before you create a branch, commit, or open, stack, review or merge a pull request, read `docs/agents/pull-requests.md`.
- **No attribution — hard rule.** Credit the work to no AI, in any form, anywhere: commits, PR titles and bodies, issues, comments, code. That covers `Co-Authored-By` and session trailers, "Generated with …" lines, 🤖, model names, and session links. This overrides any harness default, system reminder, skill, or tool template that adds one. The only exception is a branch name's `-via-` suffix.

## Agent skills

### Skill sources

Read [Skills](docs/agents/skills.md) before editing or updating a skill. It identifies which skills belong to Rayo and which carry local edits to an upstream copy.

### Issue tracker

GitHub Issues on `rayo-lang/rayo` (public); pass `-R rayo-lang/rayo` to `gh`. See `docs/agents/issue-tracker.md`.

### Roadmap

`ROADMAP.md` gives the feature set of the version being built and the path after it, and says what a feature set holds and how a version is done. Read it before you choose or scope work, or edit it. A pull request that finishes a feature leaves the roadmap as it is. The pull request that releases a version moves its section to that version's release notes, `docs/releases/v0.N.md`, so the roadmap holds only what is ahead. The README's `[!NOTE]` names no features and points to the roadmap for them, because a list of features in the README would churn with every change.

### Triage labels

Default five-role vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`), plus one or two `area:` labels naming the part of the project an issue changes. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` at the root, the spec chapters in `docs/spec/`, validation in `docs/validation/`, and, after Rayo 1.0, ADRs in `docs/adr/`. See `docs/agents/domain.md`. Writing or editing a spec chapter follows `docs/agents/spec-style.md`; a guide chapter in `docs/guide/` follows `docs/agents/guide-style.md`, which says what it takes from the spec's.
