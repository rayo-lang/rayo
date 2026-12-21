---
name: code-style
description: Use when writing or reviewing code to organize files and split functions into logical sections with a short comment above each one.
---

# Code style

## Files

- **Group types by the concept they describe.** Keep a declaration with its related kinds, payloads and short extensions. For example, `FieldDecl.swift` holds the field and its mutability keywords. `EnumDecl.swift` holds the enum, its cases and their payloads.
- **Name the file after the main type or the shared concept.** For example, `Operators.swift` can hold unary, binary and assignment operators.
- **Split a file when a distinct responsibility becomes easier to find on its own.** For a large extension, use `Type+Area.swift` and keep stored properties in `Type.swift`.
- A private extension used in only one file may live with its caller.
- Name test files for the behavior they cover and shared test helpers for what they provide.

## Types

Group stored properties by purpose with one blank line between groups. Keep variants in a consistent order across declarations, traversal and rendering.

**Declare each enum case on its own line with its own `case` keyword.** Separate logical groups with a blank line.

## Functions

- Give each function, initializer, accessor, subscript and closure one job.
- A function that coordinates steps calls them in order, checks their results and passes values on.
- Keep the mechanics of each step in its own function, close to the data it reads or changes.
- Extract a step when a branch prepares data and dispatches work, or when several branches update the same group of locals.
- Extract a repeated sequence on its third use when all three sites implement the same rule.
- Remove unused parameters, unreachable cases and checks for states the types already exclude.
- Give a complex expression a named intermediate value when the order of operations is hard to follow.

## Sections within a function

See [a short function with three steps](REFERENCE.md).

- Divide every multi-step body into sections by purpose, even when the whole body fits in ten lines.
- Start **every section**, including the first, with a short `//` sentence describing what that step accomplishes.
- Leave exactly one blank line between sections. Keep each description directly above the lines it covers.
- Start a new section when the purpose changes, such as moving from checking inputs to building a result.
- Apply the same rule inside initializers, closures, loops, branches and test bodies that contain several steps.
- Keep a single operation together. A wrapped call, a single expression or a simple dispatch needs no artificial split.
- Read just the section descriptions in order. They should explain the function's flow without having to read its statements.

## Guards, conditionals and loops

- Put conditional and loop bodies on separate indented lines.

- Always put the body of `guard … else` on its own indented lines, even for a single `return`, `throw`, `break` or `continue`.
- Keep the opening brace beside `else` and put the closing brace on its own line aligned with `guard`.

## Switch statements and expressions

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

## Parameters and arguments

- Wrap long parameter lists and put each parameter on its own indented line, with the closing parenthesis on a separate line.
- Use the same layout for multiline calls, with one argument per line.
- When chained calls represent distinct steps, start each subsequent call on its own indented line with a leading dot.
- Give tuple elements meaningful names before returning them when they contain closures or nested transformations.

## Limits

- Keep lines within 120 columns and express one idea per line.
- Limit files to 1,000 lines of code and function bodies to 50. Exclude blank lines, comments and tables of declarations or data with no logic.
