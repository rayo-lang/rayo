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
- Keep infrastructure concerns separate from the rules of the domain.

## Interfaces and data flow

- Check the actual entry points, dependencies, callers and failure modes before changing a contract.
- Use a sibling module through its existing interface and respect the direction of its dependencies.
- State why a new entry point is needed or why a change must span two interfaces before implementing it.
- If the choice is unclear and affects callers, explain what each option couples and recommend one.
- Define the value each stage produces and the next consumes. Make success, failure and any partial result explicit in that contract.
- Keep results and diagnostics typed until presentation.
- Trace a successful input and a failure through the affected interfaces.
- Check whether a new flag selects a real mode of one operation or combines two unrelated operations.

## Changes to the system

- When several modules enforce the same rule, move it to one owner and migrate the affected callers together.
- Check production callers, tests, protocol witnesses, generated code and public contracts before removing an interface.
- Remove obsolete entry points and dependencies after migrating their callers.
- Keep a protocol when implementations vary. Remove a forwarding layer if callers can use its dependency directly without learning more.
- Keep unrelated cleanup separate from the change.

## Data models and lifetimes

- Put shared facts on the enclosing value and variant-specific data on each case.
- Preserve distinctions that later consumers need to inspect, transform or reproduce the input.
- Represent missing information explicitly when recovery can produce a partial result.
- Keep mutable state with its limits. Verify that nested operations restore it on success and failure.
- Identify which owner releases each resource on every exit path.
- Check for repeated traversals and allocations before introducing intermediate collections.
