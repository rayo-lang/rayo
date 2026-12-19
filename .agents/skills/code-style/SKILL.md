---
name: code-style
description: Use when writing or reviewing code to organize files and split functions into logical sections with a short comment above each one.
---

# Code style

## Files

- Give each primary type a file named after it. Group related files in a directory.
- Keep a nested type or private helper with its sole owner. Give shared types and standalone parameter, result and error types their own files.
- Keep stored properties in `Type.swift`. Split a large type by area or conformance into `Type+Area.swift` files.
- Name extension files after the type they extend. Keep short, closely related conformances and their small helper types in the protocol's file.
- A private extension used in only one file may live with its caller.
- Name test files for the behavior they cover and shared test helpers for what they provide.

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

## Guard statements

- Always put the body of `guard … else` on its own indented lines, even for a single `return`, `throw`, `break` or `continue`.
- Keep the opening brace beside `else` and put the closing brace on its own line aligned with `guard`.

## Switch statements and expressions

- Put each case body on its own indented line, even when it returns a single value.
- Keep patterns that share a body together in one case.

## Parameters and arguments

- Wrap long parameter lists and put each parameter on its own indented line, with the closing parenthesis on a separate line.
- Use the same layout for multiline calls, with one argument per line.
- When chained calls represent distinct steps, start each subsequent call on its own indented line with a leading dot.

## Limits

- Keep lines within 120 columns and express one idea per line.
- Limit files to 1,000 lines of code and function bodies to 50. Exclude blank lines, comments and tables of declarations or data with no logic.
