---
name: code-style
description: Use when writing or reviewing code to organize files, functions, blocks and lines.
---

# Code style

## Files

- Give each primary type a file named after it. Group related files in a directory.
- Keep a nested type or private helper with its sole owner. Give shared types and standalone parameter, result and error types their own files.
- Keep stored properties in `Type.swift`. Split a large type by area or conformance into `Type+Area.swift` files.
- A private extension used in only one file may live with its caller.
- Name test files for the behavior they cover and shared test helpers for what they provide.

## Functions

- Give each function, initializer, accessor, subscript and closure one job.
- A function that coordinates steps calls them in order, checks their results and passes values on.
- Keep the mechanics of each step in its own function, close to the data it reads or changes.
- Extract a step when a branch prepares data and dispatches work, or when several branches update the same group of locals.
- Separate distinct steps with one blank line. Keep the lines of a single step together.
- Give a complex expression a named intermediate value when the order of operations is hard to follow.

## Limits

- Keep lines within 120 columns and express one idea per line.
- Limit files to 1,000 lines of code and function bodies to 50. Exclude blank lines, comments and tables of declarations or data with no logic.
