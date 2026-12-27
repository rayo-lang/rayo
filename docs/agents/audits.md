# Reviewing a module

Run the layout checker from the repository root with the Swift 6.4 toolchain on macOS or Linux. It uses SwiftParser and SwiftSyntax from the active toolchain.

```sh
python3 scripts/check_style.py --base origin/main
python3 scripts/check_style.py --audit Sources/RayoOwnership
python3 -m unittest discover -s scripts/style
```

The first command checks added Swift lines since the merge base, including staged, unstaged and untracked files. Linux CI checks the pull request merge against its first parent. Neither mode measures performance.

A path checks whole files or directories. The command reports a file, line, rule and action. Exit 0 means no findings, 1 means findings and 2 means a tool or usage error.

## What the checks cover

- Each enum element has its own case declaration.
- A switch label can group up to three plain `.caseName` patterns on one line. Wrapped labels, longer lists, payload patterns and `where` clauses require one pattern per line. The body starts below the label.
- A guard, conditional or loop starts its body below the opening brace.
- Wrapped function and initializer parameter lists and call argument lists with multiple items put each item and the closing parenthesis on separate lines.
- Lines fit in 120 characters, including comments. The checker counts Swift characters, so a tab counts once.
- `--audit` flags function and initializer parameters without a leading ownership convention. Swift rejects these modifiers on subscript indices, so the checker skips those indices.
- The audit also flags functions, initializers and explicit accessors with over 50 lines containing tokens. Check required signatures and data tables by hand. Audit prompts do not block CI.

## How to audit a module

1. Inventory source files, public entry points, callers and test suites. Follow [the compiler stages](compiler-stages.md) through one valid input and one failure. Record where each decision happens, which types preserve it and which stage reports errors.
2. Apply `system-design`. Look for contradictory states, repeated traversals, forwarding layers and missing cleanup. Check branches, loops, early exits and lifetime boundaries. Test a suspected behavior defect before changing it.
3. Apply `modern-swift`. Inspect copies, closure captures, shared identity, buffer lifetimes and typed errors. Check each assumption at the receiving end of a call.
4. Apply `code-style` and `code-comments`. Read whole functions for cohesion and section boundaries. Read comments against the exact operations below them. Check public payloads, names, diagnostic wording and examples.
5. Report confirmed defects separately from design concerns and formatting counts. Give a source location, observable consequence, proposed correction and test for each significant finding. Identify untested paths and distinguish measured costs from code inspection.

Use the affected-test runner for changes. Run performance comparisons only in a [controlled environment](../../Benchmarks/README.md#compare-two-revisions).
