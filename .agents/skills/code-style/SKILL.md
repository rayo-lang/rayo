---
name: code-style
description: Read first before writing or reviewing code. Covers file organization, logical sections, readable statements and concrete layout limits.
---

# Code style

Use `system-design` for stage boundaries and cohesion. This skill governs how readers find related code and follow each step.

## Files

- Keep an extension with the concept it extends. Combine small extensions for one purpose in a shared file.
- **Group types by the concept they describe.** Keep a declaration with its related kinds, payloads and short extensions. For example, `FieldDecl.swift` holds the field and its mutability keywords. `EnumDecl.swift` holds the enum, its cases and their payloads.
- **Name the file after the main type or the shared concept.** For example, `Operators.swift` can hold unary, binary and assignment operators.
- **Split a file when a distinct responsibility becomes easier to find on its own.** For a large extension, use `Type+Area.swift` and keep stored properties in `Type.swift`.

## Types

Group stored properties by purpose with one blank line between groups. Place related limits with the state they constrain. Keep variants in a consistent order across declarations, traversal and rendering.

**Declare each enum case on its own line with its own `case` keyword.** Separate logical groups with a blank line.

## Functions

**A function does one job, as one of two kinds.** This covers every body: initializers, accessors, subscripts and closures too.

- **An orchestrator** only runs its steps: each line calls a step, binds or tests a step's result or an argument, or returns. Passing a step values and reading its result's fields count as calling it.
- **A leaf** does its job with mechanics: it reads and writes its own state and arguments, and calls primitives (standard-library operations, and its own type's members that only read or write its stored state), its own helpers, or itself on part of its input. A body with any line of mechanics is a leaf.

**A body that takes on a second job gets a function extracted**: a block whose opening comment could be a doc comment, mechanics that feed a `switch` handing off to different steps, parallel locals set in the same branches, or a body over the limit. A step takes what its caller already holds, returns what its caller needs in the shape it uses, and says in its result when it fails, so its caller hands the next step a value already tested.

## Blocks

**Separate logical steps with exactly one blank line.** Give each section of a multi-step body a short opening comment that describes its purpose. A sequence of self-explanatory step calls can use their names as descriptions. Keep a single operation together, including its guard and failure path. A single-step body needs no section heading.

```swift
// Parse the user file and the bundled prelude.
let file = parse(source)
let standard = parse(prelude)

// Combine the declarations for name resolution.
guard let file, let standard else {
    return nil
}
return Module(file, standard)
```

## Lines

**Write one pattern per line in a `switch`.** Group patterns that share a body under one `case`. Indent each additional pattern one level and put the body on its own line, even for a single expression.

```swift
switch kind {
case .intLiteral,
    .boolLiteral,
    .name(.unqualified, _),
    .name(.implicit, _):
    []
case .name(.explicit(let base), _):
    [.expression(base)]
}
```

**A line does one thing and fits in 120 columns.** Put the body of a guard, conditional or loop between braces on separate lines. Keep a simple computed property readable on one line.

- When a declaration's parameter list wraps, put each parameter on its own line, including the first. Put the closing parenthesis on a line of its own. Use the same layout for a wrapped argument list.
- Make a second substantial call visible. Bind the intermediate value by its meaning or start each chained operation on a new line. Keep trivial property access together.
- Name the pieces of a tuple before returning it when any element contains a closure or nested transformation. Avoid hiding work in a return expression.

```swift
let compilation = compile(sources, paths: paths, for: invocation)
return compilation.finish(paths: paths, files: &files)
```

## Limits

**A file holds at most 1000 lines of code, and a function body at most 50**; blank and comment lines don't count. A data table, one declaration per case with no logic, such as an enum of error codes or a test's arguments, is exempt from these limits, though not from the other rules.

## Tests

**A test file is named for the behaviour its suites cover**, such as `MoveTests.swift`, in place of the Files rule, and a helper that several share for what it helps with. Tests check what code gives; how a cost grows is the benchmarks' job.

## Before you open a pull request

Review changed code against these rules. Separate unrelated cleanup from the behavior change. Check whole functions around changed lines for readability even when the automated checks pass.
