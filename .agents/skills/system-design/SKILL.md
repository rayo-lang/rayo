---
name: system-design
description: Use before implementing or reviewing a change to decide stage responsibilities, data models, interfaces and reuse.
---

# System design

Aim for the smallest change in the right module: reuse existing concepts and keep interfaces small.

Apply the first three gates before editing and the last two after the behavior works. Review the result by tracing one successful input and one failure through the affected stages. Use `code-style` for layout, `modern-swift` for Swift language choices and `code-comments` for names and explanations.

The gates speak `codebase-design`'s vocabulary: **module**, **interface**, **implementation**, **seam**, **adapter**. Each gate says what it needs of a term; load `codebase-design` when the shape of an interface is itself the question.

## 1. Root problem

State the problem in one sentence without naming a solution. Describe the missing behavior or violated invariant, not the requested type, function, or patch.

If the sentence still assumes the proposed fix, restate it until another valid implementation could satisfy it.

**Done when:** the symptom follows from the problem, but the solution does not appear in the statement.

## 2. Owning module

Place each decision in the first stage responsible for answering it. Parsing records a move, semantic checking resolves its operand, and ownership checks whether that operand is still available on every incoming path. Later stages consume the answer. Keep I/O, synchronization and resource management independent of language policy.

Design the values between steps before writing the dispatcher. Each step takes the previous result directly, such as `parsed.check()` producing a checked module. Give each output one call that composes the common steps. Preserve typed values and diagnostics up to the presentation boundary. Attach a source location only when the failure has one.

Distinguish a source file, a module assembled from files, and a build product. Entry point and reachability rules belong to the product that needs them. A library may contain an ordinary function named `main`.

Name the smallest module that owns the behavior and the level where it lives: target, directory, subsystem, type, or file.

Map it:

- **Interface:** everything a caller must know to use it, in `codebase-design`'s sense; here, chiefly the few entry points callers use to make it do work, the values that cross its seam with them, and the invariants and error modes that hold there.
- **Implementation:** everything else, used only inside the module.

Verify only the map entries the change depends on: relevant build dependencies, exported surface, and sibling references to what you take to be implementation. Treat code and build configuration as authoritative over prose.

Implement inside the owner. Reach sibling modules only through their interfaces and along existing dependency edges.

Explain the design decision before coding when the change needs either:

- a new entry point in an interface, including why no existing one fits; or
- changes to two modules' interfaces, including why the behavior does not belong wholly to one.

**Done when:** you can name the owner, its level, the seam used, and any interface deliberately changed.

## 3. Existing concept

Search by behavior, not by the name you plan to introduce. Inspect the owning module and its callers, then name the closest existing type, function, or extension point.

Apply the reasons-to-change test. Would the same future requirement change both pieces of code?

- One job: they are one concept. Widen the existing concept and migrate every affected caller in this change.
- Two jobs: keep them separate, even when the code looks similar.

A flag or mode added only to make one module serve two callers is evidence that its two uses need two modules. So is sharing across modules intentionally kept independent.

When the evidence is genuinely inconclusive and the choice changes a module's interface, surface the two meanings, what each option couples, and one recommendation before editing.

**Done when:** you have named the closest existing concept and decided reuse or separation from its reasons to change.

### Represent the distinctions consumers need

- Put shared facts on the enclosing value and variant-specific data on the corresponding enum case. A name can have an unqualified, implicit or explicit base. A separate Boolean for each would permit contradictory states.
- Keep the original bytes in the source file. Give tokens and syntax nodes locations into that file. Distinguish a coordinate from a span and a name's location from its enclosing declaration. Check exact source slices, including delimiters, grouped declarations and line endings.
- Preserve syntax that callers need to inspect or rewrite. Reuse unary negation for negative literals and keep their unsigned magnitude until the destination type is known. Preserve enum identity until representation decisions are needed.
- Share the parts of valid and recovered declarations that have identical meaning. Model missing pieces explicitly where recovery needs them. Check that the next valid declaration still parses.
- Put related mutable state and its limits together. Verify that nested operations restore state on success and failure. Decide who owns each resource, who may borrow it, and who ends its lifetime on every exit.

## 4. Repetition created by the change

Inspect every touched site for repeated call sequences, guards, unwrapping, or logic that differs only by a value. At the third occurrence, extract only when the reasons-to-change test says the sites are one concept.

Name the extraction for its meaning and place it where its next caller will look. Leave coincidental similarity separate.

**Done when:** every repetition introduced or exposed by the change is either consolidated or deliberately independent.

## 5. Less code

Trace every changed line back to the root problem. Remove surface area the change does not need:

- parameters no caller varies;
- cases no input reaches;
- seams with one adapter, such as a protocol only one type conforms to: something must vary across a seam before it earns one;
- modules that only forward, whose deletion would move no complexity into their callers; and
- handling for states the types already exclude.

Search production and test callers before retaining an overload, pass-through wrapper or second representation. Check protocol witnesses, generated callers and public API commitments before deleting one. For a hot path, trace allocations and repeated traversals, especially when concatenating mapped arrays just to visit their elements.

Remove only excess created by this change. Adjacent cleanup is separate work.

**Done when:** deleting any remaining changed line would break the required behavior, the chosen seam, or a rule of the `code-style` skill.
