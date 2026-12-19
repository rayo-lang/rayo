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
