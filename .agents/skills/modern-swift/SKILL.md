---
name: modern-swift
description: Read before writing or reviewing Swift. Covers Swift 6.4 ownership, storage, control flow, typed errors and testing.
---

# Modern Swift

**Code is written in the newest Swift that Swift 6.4 compiles, in the Swift 6 language mode, using only what plain `swift build` compiles**: no experimental or upcoming feature flag, and no underscored name.

Express ownership at the boundary where a value changes hands. Check the generated work before making performance claims. A Swift array assignment can share storage until mutation.

## Types

- **A type is `~Copyable`**, unless the code needs two copies of one value: an array or a tuple holds it, or a protocol or generic it is used with requires `Copyable`.
- **A class stands only for shared mutable identity, inheritance or a weak reference.** A value with an identity is a noncopyable struct that each step takes `inout`, and one that must be released releases it in its `deinit`.
- **A `consuming` method that hands the value on ends it with `discard self`**, which needs stored properties that are all trivial.
- **A noncopyable value leaves an optional through `take()`**, and is read with a `switch` over the borrowed optional, since `map` can't reach it.

## Parameters and locals

- Leave subscript indices in their plain form. Swift 6.4 rejects ownership modifiers on these parameters.
- **Name each parameter's convention.** Use `borrowing` to read it, `consuming` to keep or end it, and `inout` to change it. Match an externally required signature for an override or witness. A borrowed parameter's copies are written `copy x`. Iterate a borrowed array through its span's indices or over `copy xs`.
- **A local handed on at its last use is handed with `consume x`.** Read any other fields first. Check closure captures and early exits for unintended copies.
- **Use `some P` for one generic argument** when no other type needs to refer to it. Name the generic when its identity connects multiple parameters or the result. A protocol that permits noncopyable conformers still needs `~Copyable` on generic parameters that accept them.

## Access

- **A computed property that returns a stored value reads it with `borrow`, and writes it with `mutate` when callers write it**, in place of `get` and `set`. A class's `var`, and a property that computes a new value, keep `get` and `set`.
- **A place reached more than once through a lookup is held in a `MutableRef`**, and a variable's value is named again through a `Ref`, without a copy.

## Storage

- **A heap value with one owner is a `UniqueBox`**, in place of a class that boxes it. A noncopyable recursive type holds its children this way.
- **A growable buffer is a `UniqueArray`.** An `Array` stands where the buffer is copied, its holder is copyable, or the code needs a literal or a collection member `UniqueArray` lacks, such as `map` or `last`.
- **A buffer of fixed size is an `InlineArray`, written `[N of T]`**, in place of a tuple of one type.
- **Contiguous memory is read through a `Span` and written through a `MutableSpan` or an `OutputSpan`**, in place of an unsafe buffer pointer. A function that reads elements by index takes a span its caller makes, since returning one is outside the language. A loop over a local collection, and a single subscript, stay as they are.
- **Unsafe pointers appear only in calls to C, LLVM or the operating system**: an out-parameter the call fills, a buffer inside the narrowest `withUnsafe…` closure, or the context handed to a new thread.

## Control flow and errors

- **A value a `switch` or `if` picks is an expression**, bound with `let`, returned once before it, or the body's one expression, in place of a `var` set in each branch or a `return` in each case. A branch is one expression or a `throw`; one that needs statements is a step to extract.
- **A function that throws one kind of error names it**, `throws(E)`, in place of a bare `throws`, and a generic `throws(E)` takes the place of `rethrows`. A `do` whose block holds a `throw` statement is `do throws(E)`, and one `catch` switches on the error, in place of a `catch` per case.
- Translate a thrown infrastructure failure into a typed diagnostic at the stage that owns the operation. Keep its cause available for reporting. Use a default argument when the default is independent of instance state.

## Tests

- **Tests use Swift Testing, and a raw identifier names each test.**
