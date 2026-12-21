---
name: system-design
description: Use before implementing or reviewing a change to assign responsibilities, define module interfaces and trace data flow across the system.
---

# System design

## Responsibilities

- Describe the missing behavior or broken invariant in one sentence that leaves the implementation open.
- Trace the relevant callers and dependencies to the smallest module that has enough information to decide the rule.
- Keep the decision and its diagnostics together. Give callers the result and keep recovery details private.
- Group responsibilities that change for the same reason. Separate those that can change independently, even when their code looks alike.

## Interfaces and data flow

- Check the actual entry points, dependencies, callers and failure modes before changing a contract.
- Use a sibling module through its existing interface and respect the direction of its dependencies.
- State why a new entry point is needed or why a change must span two interfaces before implementing it.
- If the choice is unclear and affects callers, explain what each option couples and recommend one.
- Define the value each stage produces and the next consumes. Make success, failure and any partial result explicit in that contract.
- Check whether a new flag selects a real mode of one operation or combines two unrelated operations.

## Changes to the system

- When several modules enforce the same rule, move it to one owner and migrate the affected callers together.
- Remove obsolete entry points and dependencies after migrating their callers.
- Keep a protocol when implementations vary. Remove a forwarding layer if callers can use its dependency directly without learning more.
- Keep unrelated cleanup separate from the change.

## Compiler stages

- Trace a successful input and a failure through the stages. Parsing records a move, semantic checking resolves the operand, and ownership decides whether the value is available on each incoming path.
- Let each operation take the result of the previous one. For example, `parsed.check()` produces a checked module. Give each output one call that composes the steps it needs.
- Keep results and diagnostics typed until presentation. Attach a source location only when the failure has one. Keep file access, synchronization and resource management independent of language policy.
- Distinguish a source file, a module assembled from files and a build product. The product determines entry point and reachability rules. A library can contain an ordinary function named `main`.

## Data models and lifetimes

- Put shared facts on the enclosing value and variant-specific data on each case. Model unqualified, implicit and explicit names as alternatives so contradictory combinations are impossible.
- Keep original bytes in the source file. Give tokens and syntax nodes locations into it. Distinguish a coordinate from a span and a name's location from its declaration. Check exact slices for delimiters, grouped declarations and line endings.
- Preserve syntax needed for inspection and rewriting. Represent negation as an operation and keep the unsigned magnitude until the destination type is known. Preserve enum identity until the compiler selects a representation.
- Share common parts of complete and recovered declarations. Model missing pieces explicitly and verify that the next valid declaration still parses.
- Keep mutable state with its limits. Check that nested operations restore state on success and failure and that each resource has an owner responsible for cleanup on every exit.
- Trace allocations and repeated traversals before introducing intermediate collections. Check production and test callers, protocol witnesses, generated callers and public contracts before removing an interface.
