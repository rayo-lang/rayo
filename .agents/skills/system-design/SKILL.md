---
name: system-design
description: "The design standard for engineers and reviewers: the principles that decide where code belongs, what a module owns and when a design has to change before a feature is added. Use before writing or changing production code, when planning a refactoring, when reviewing a pull request, and when auditing a module or the whole codebase."
---

# System design

The engineer and the reviewer follow the same standard. Working code with a wrong design is not done.

The words **module**, **interface**, **depth** and **seam** mean what `/codebase-design` says. The repo's own rules, in `AGENTS.md`, its docs and its other skills, apply as well, and win over this skill.

## Before you write code

State the missing behavior or the broken rule in one sentence that leaves the implementation open. Read the module you are about to change, not only the lines, and its callers. Then answer these, and put the answers in the pull request under **What changed** in a few sentences, leaving out any with nothing to say:

1. **Owner.** Which module owns this knowledge or decision? If none does, which new one should?
2. **Reason to change.** Does the change fit the one reason that module has to change? If not, it goes elsewhere.
3. **Existing rule.** Is the rule, or a part of it, already written somewhere? Search for it. Use it or move it; don't write it again.
4. **State.** Which mutable state does this add, who owns it, and when does it end? Can a parameter, a result or a new type replace it?
5. **Contract.** Which interfaces does the change add or alter, and why won't the existing ones do? Follow one success and one failure through each.
6. **Deletion.** What does the change make unnecessary? Delete it in the same change.

A change that only fixes a typo, a text or a test needs no design answers.

## Change the design first

Stop and change the design, or hand back with the question, when:

- the fix is a special case, a flag or an exception for one caller;
- the fix repairs an earlier fix in the same place;
- the module already has another reason to change, and this adds one more;
- you must know what another module does inside to get it right;
- the same rule or decision has to be edited in more than two places;
- callers must save and restore a module's state themselves, or a way out leaves it unrestored;
- calls must happen in an order that nothing enforces.

If the right design is unclear and the choice affects callers, explain what each option couples and recommend one. Say what is wrong with the design, what it should be, what it costs, and how established projects of the same kind solve it. Never patch around it or leave it for later.

## Principles

### Responsibilities
- **Single responsibility.** A module has one reason to change. Reasons come from what the program is asked to do, not from bug fixes.
- **Cohesion.** Parts are together because they do one task, not because they run at the same time or are of the same kind.
- **Common closure.** What changes together lives together; what changes for different reasons lives apart.
- **Information expert.** Behavior goes where the data is.
- **Information hiding.** A module hides one decision that may change. Don't split by the order in which things run: that spreads one decision over many modules.
- **Protected variations.** A stable interface goes around what is known to vary.

### Interfaces
- **Deep modules.** Much behavior behind a small interface. A simple interface matters more than a simple implementation.
- **Interface segregation.** A caller sees only what it needs.
- **Explicit dependencies.** What a module needs is in its constructor or parameters.
- **Law of Demeter; tell, don't ask.** Don't reach through one object into another. Ask the object to act instead of deciding on its state from outside.
- **Command-query separation.** A method changes something or answers a question, not both.
- **One operation.** A flag selects a mode of one operation. Two unrelated operations get two entry points.
- **Explicit outcomes.** The interface says what success, failure and a partial result look like. A partial result shows what is missing.

### Dependencies
- **Acyclic and stable.** Dependencies point one way, toward what changes less.
- **Dependency inversion.** Rules don't depend on details such as a file format.
- **Different layer, different abstraction.** Each layer works in its own terms and carries nothing that only another layer needs.
- **Connascence.** If a change in one place forces a change in another, the two are coupled. The stronger the coupling, the closer they must be. Order and shared values are strong; a shared name is weak.
- **Temporal coupling.** If B must run after A, let B need a result that only A can produce.

### Types and state
- **Liskov substitution.** A subtype keeps every promise of its base type, so callers need no special case for it. A switch over a closed set of cases is fine when a missing case is pointed out.
- **Composition over inheritance.** Reuse code by holding an object. Derive only where the subtype is used as its base type.
- **Open to extension** where a second variation exists. Before that, it is over-engineering.
- **Illegal states can't be represented.** No flag beside a value that says whether it is valid, and no field that is valid only at certain times. What all cases share goes on the enclosing type; what only one case has goes on that case.
- **Parse, don't validate.** A check returns a type that proves it was done, so nobody checks again.
- **Immutable results.** State that must change has one owner and a short life. Rules are functions from values to values.
- **Resource ownership.** Every resource has one owner, which releases it on every way out, failures included.

### Simplicity
- **Beck's four rules,** in this order: the tests pass, the code shows its intention, nothing is duplicated, there is nothing extra.
- **Don't repeat yourself** is about knowledge. One rule with two owners is duplication, however different the code looks. Two rules that look alike but change for different reasons are not. For a repeated sequence of steps, `code-style` says when to extract it.
- **The wrong abstraction** costs more than duplication. Shared code that collects flags and special cases goes back into its callers, and is then extracted anew.
- **You aren't gonna need it.** No code without a user today, and no abstraction, parameter or hook for a need nobody has yet.

### Smells
A smell is a sign to look closer, not a fault by itself. It becomes a finding when you can name the principle it breaks and what it costs.

- **Mysterious name.** The name doesn't say what the thing does or holds. If no honest name fits, the design is unclear.
- **Feature envy.** A method uses another object's data more than its own.
- **Data clumps.** The same few fields or parameters travel together and should be one type.
- **Primitive obsession.** A string or number stands in for a concept that deserves its own type.
- **Repeated switches.** The same decision over the same cases is made in several places.
- **Shotgun surgery.** One logical change needs edits in many files.
- **Divergent change.** One module is edited for several unrelated reasons.
- **Message chains.** A caller walks through several objects to reach the one it needs.
- **Middle man.** A type or function mostly passes calls on.
- **Refused bequest.** A subtype ignores or overrides most of what it inherits.
- **Temporary field.** A field is set only during some calls.
- **Long parameter list.** A function takes more than its callers can easily keep straight.

### Best practices
- **Test features, not code.** Tests go through a module's interface, so that a refactoring doesn't break them.
- **A new case is pointed out.** When a new kind of thing is added, the compiler or a test names every place that must handle it.
- **Guard the design.** A rule that a small test can check, such as an allowed dependency, gets that test.

## Size and existing code

- **Length alone is no design fault.** Length together with several reasons to change is. The size limits in `code-style` still hold, and a split made to meet them follows a responsibility.
- **Splitting over files separates no responsibilities** while the parts share their state. A `Type+Area.swift` file organizes a type. A new responsibility gets a module of its own with its own state.
- **Code that breaks these rules is no example.** Don't add to it and don't copy its style. Tidy what your change needs in a separate refactor pull request that the change is based on, and keep unrelated cleanup out of both.
- Before you remove an interface, check who depends on it: production code, tests and users outside the repo.
- Before a large refactoring, record what the code does now, so that you can compare it after every step.
- Split a class that does too much in steps: give a responsibility its own class with its own state, move the callers, delete the old code. A split that must pass half of the old class along is worse than none.

## Reviewing

Review the design before the details, and against the whole module, not only the diff: a pull request can look fine and still add to a module that does too much.

1. Read the design answers under **What changed** and check them against the code. If they are wrong, or missing where they are needed, that is a finding.
2. Go through "Change the design first". Where a change meets one of its points, look closer: it is a finding if it passes step 4.
3. Search for the rule that the change implements. If another module already owns it, that is a finding.
4. Name the principle, show the lines, say what it costs, and say what the design should be. Without a cost or a better design, leave it out.

Rank a design finding by its harm, as `docs/agents/pull-requests.md` ranks any other. "It works", "it is only a small addition" and "the code around it is like that" don't settle one. If fixing it does not fit into the pull request, the redesign is done first, in one of its own.

## Reviewing a whole codebase

- Start where the code is both complex and often changed: `git log` shows how often, and which files change together.
- Trace a real coming change through the code and count the places it touches.
