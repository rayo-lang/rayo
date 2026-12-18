---
name: code-design
description: Use before implementing or reviewing a change to decide who owns the behavior, what callers need, and whether to reuse an existing abstraction.
---

# Code design

## Before editing

- Describe the missing behavior or broken invariant in one sentence that leaves the implementation open.
- Trace the relevant callers and dependencies to the smallest module that has enough information to decide the rule.
- Keep the decision and its diagnostics together. Give callers the result and keep recovery details private.
- Search by behavior for an existing type or function before adding one.
- Group responsibilities that change for the same reason. Separate those that can change independently, even when their code looks alike.
- Give each type one responsibility. A group of members that uses separate state may belong in a type of its own.

## Interfaces

- Check the actual entry points, dependencies, callers and failure modes before changing a contract.
- Use a sibling module through its existing interface and respect the direction of its dependencies.
- State why a new entry point is needed or why a change must span two interfaces before implementing it.
- If the choice is unclear and affects callers, explain what each option couples and recommend one.
- Let each step return a value the next step can use directly. Represent failure explicitly and check it once.
- Check whether a new flag selects a real mode of one operation or combines two unrelated operations.

## After implementation

- When a sequence appears a third time, extract it if all uses implement the same rule. Migrate the affected callers together.
- Remove unused parameters, unreachable cases and checks for states the types already exclude.
- Keep a protocol when implementations vary. Remove a forwarding layer if callers can use its dependency directly without learning more.
- Keep unrelated cleanup separate from the change.
