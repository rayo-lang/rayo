---
name: code-style
description: Read before writing, changing or reviewing any code in this repo, every time. Says which compiler stage code goes in, how it is split into files, types and functions, how a body is laid out, and the audit every pull request passes.
---

# Code style

Code a reader takes in at a glance: each stage its own questions, each file one concept, each type one job, each function a few steps a reader can see.

## Stages

**A change goes in the stage that owns the question it decides**, such as what the text says, what it means, or what each place holds on each path. That stage answers the question whole and reports every error the answer gives; a later stage takes the answer as given, and an earlier one leaves the question alone, even where it could answer it. A type checker that reports a move out of a borrowed parameter answers the ownership pass's question, so the rule is in the wrong stage.

## Files

- **A file holds one primary type and is named after it.** Its parts stay with it, its kind enum, a case's payload or a private helper, when nothing else stores them. A private extension of another type may sit in the file that uses it.
- **Every other type gets a file of its own**, however small: one that several types store, or one that is only thrown, returned or passed. A family of them shares a directory, such as `AST/`.
- **A type may spread over `Type+Area.swift` files**, one area of its job or one conformance each, with its stored properties in `Type.swift`.

## Types

**A type does one job: it has one reason to change.** By the **reasons-to-change test**, two pieces of code are one job when the same future requirement would change both. A group of members with state the rest doesn't touch, or a name that needs *and* or a vague noun such as *Manager*, shows a second job: it becomes a type of its own, with its own state and a narrow interface. Moving members to an extension file is no split.

## Functions

**A function does one job, as one of two kinds.** This covers every body: initializers, accessors, subscripts and closures too.

- **An orchestrator** only runs its steps: each line calls a step, binds or tests a step's result or an argument, or returns. Passing a step values and reading its result's fields count as calling it.
- **A leaf** does its job with mechanics: it reads and writes its own state and arguments, and calls primitives (standard-library operations, and its own type's members that only read or write its stored state), its own helpers, or itself on part of its input. A body with any line of mechanics is a leaf.

**A body that takes on a second job gets a function extracted**: a block whose opening comment could be a doc comment, mechanics that feed a `switch` handing off to different steps, parallel locals set in the same branches, or a body over the limit. A step takes what its caller already holds, returns what its caller needs in the shape it uses, and says in its result when it fails, so its caller hands the next step a value already tested.

## Blocks

**A body with several steps runs them as blocks separated by one blank line**, each block one step. A leaf's block opens with a comment when its step isn't plain from its lines, and a case or branch whose rule a reader couldn't read off its condition carries a comment saying the rule. An orchestrator's call names say its steps.

## Lines

**A line does one thing a reader takes in at once, and fits in 120 columns.** A chain a reader has to unpick becomes a named step or a named local.

## Limits

**A file holds at most 1000 lines of code, and a function body at most 50**; blank and comment lines don't count. A data table, one declaration per case with no logic, such as an enum of error codes or a test's arguments, is exempt from these limits, though not from the other rules.

## Tests

**A test file is named for the behaviour its suites cover**, such as `MoveTests.swift`, in place of the Files rule, and a helper that several share for what it helps with. Tests check what code gives; how a cost grows is the benchmarks' job.

## Before you open a pull request

**Audit every file, type, function and line you add or change against each rule here and in `modern-swift`, and every comment and name against `code-comments`**, and fix what falls short. Before you change a file, type or function that already breaks a rule, tidy it in a `refactor` pull request of its own, and open your change on that branch.
