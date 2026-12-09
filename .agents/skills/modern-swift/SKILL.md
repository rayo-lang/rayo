---
name: modern-swift
description: Read before writing Swift that declares a type or a parameter, hands out a stored property, or works on a buffer or pointer. Says which of Swift 6.4's ownership forms (~Copyable, borrowing, consuming, consume, copy, discard self, borrow and mutate accessors, Ref, MutableRef, UniqueBox, UniqueArray, InlineArray, Span, MutableSpan, OutputSpan, Optional.take) code uses by default, and the cases that force the plain form.
---

# Modern Swift

**Code uses these forms by default, so that copies, reference counting and heap allocation happen only where the code asks for them. The plain form, such as a class, an `Array` or a copyable struct, stands only where the form can't express what the code does**, and each entry below names those cases.

## Owners

**A type is a `~Copyable` struct or enum.** It stays copyable only where the code needs two copies of one value: it is an `Array`'s or a tuple's element, it is `CustomStringConvertible`, a generic or protocol it is used with requires `Copyable`, `Optional.map` or a collection algorithm must reach it, or two holders each keep it.

**A class stands only where a struct can't**: several holders keep one instance and each sees the others' changes, a type inherits, or a reference is `weak`. A value whose identity matters, such as a cursor, a builder or a table that each step updates in turn, is a `~Copyable` struct that each step takes `inout`, and one that must be released, such as an LLVM handle, releases it in its `deinit`.

**A `consuming` method that hands the value on ends it with `discard self`**, so `deinit` doesn't release what the new owner holds. A type allows it only when its stored properties are all trivial, such as handles and integers: a `String`, array or class field rules it out.

```swift
/// An LLVM module this compiler owns, disposed of when its owner is done with it.
struct OwnedModule: ~Copyable {
    private let ref: LLVMModuleRef

    init(_ ref: LLVMModuleRef) { self.ref = ref }

    deinit { LLVMDisposeModule(ref) }

    /// Hands the module to an owner that disposes of it in its turn, such as an execution engine.
    consuming func release() -> LLVMModuleRef {
        let ref = self.ref
        discard self
        return ref
    }
}
```

**A noncopyable value is moved out of an optional with `optional.take()`, which leaves `nil`, and read with a `switch` over the borrowed optional, which borrows its payload**, as `depth(of:)` under [Storage](#storage) does.

## Parameters and locals

**Every parameter names its convention: `borrowing` when the function reads it, `consuming` when it stores or ends it, `inout` when it changes it in place.** A `borrowing` parameter is never copied behind the code's back: where the body needs a copy, it writes `copy x`, and a loop over a borrowed array runs over its span's indices or over `copy xs`.

**A local handed on at its last use is handed with `consume x`**, so it moves instead of being copied, and the compiler rejects any later use.

```swift
func store(_ name: consuming String, into names: inout UniqueArray<String>) {
    names.append(consume name)
}

store(consume name, into: &names)
```

## Access

**A computed property that hands out a stored value reads it with a `borrow` accessor**, in place of the copy a `get` returns, and, when callers write it, writes it with a `mutate` accessor, in place of `set`. `borrow` pairs with `mutate` alone. The accessor returns a stored property of the struct or enum itself, a class's `let`, another property with such accessors, or a global `let`; a class's `var`, and a property that computes a new value, keep `get` and `set`.

```swift
var items: UniqueArray<Int> {
    borrow { storage }
    mutate { &storage }
}
```

**A place reached more than once through a lookup is held in a `MutableRef(&place)`**, in place of a lookup per use. **A second name for a value a variable holds is a `Ref(value)`**, in place of a `let` that copies it. A subscript's result is a temporary copy, so a `Ref` to it saves nothing; a looked-up value read more than once is bound with `let`.

```swift
var count = MutableRef(&counts[word, default: 0])
count.value += 1
```

## Storage

**A heap value with one owner is a `UniqueBox`**, in place of a `final class` that boxes it. A recursive type holds its children this way; it stays an `indirect` copyable enum only where its values are copied, as a syntax tree's are.

```swift
/// A binary tree of integers, each node owning its children.
struct Tree: ~Copyable {
    var value: Int
    var left: UniqueBox<Tree>?
    var right: UniqueBox<Tree>?
}

func depth(_ tree: borrowing Tree) -> Int {
    1 + max(depth(of: tree.left), depth(of: tree.right))
}

func depth(of child: borrowing UniqueBox<Tree>?) -> Int {
    switch child {
    case .some(let box): depth(box.value)
    case .none: 0
    }
}
```

**A buffer whose size is fixed when the code is written is an `InlineArray`, written `[N of T]`**, in place of a tuple of one type or an `Array` of a fixed count. A copy of it copies all `N` elements.

```swift
var registers: [4 of Int] = .init(repeating: 0)
```

**A growable buffer is a `UniqueArray`.** An `Array` stands only where the code copies the buffer, its holder must stay copyable, or it needs what `UniqueArray` lacks: an array literal, or a `Sequence` or `Collection` member such as `map`, `filter`, `sorted`, `enumerated()` or `last`.

**Contiguous storage is read through a `Span`** (`array.span`, `string.utf8.span`, `string.utf8Span`), in place of `withUnsafeBufferPointer`, and written through a `MutableSpan` or an `OutputSpan` (`Array(capacity:initializingWith:)`, `UniqueArray(capacity:initializingWith:)`, `withTemporaryAllocation`), in place of `Array(unsafeUninitializedCapacity:)` and unsafe scratch buffers.

- **A function that reads a run of elements by index takes a `Span`, and its caller makes it**, so one function serves an `Array`, a `UniqueArray` and an `InlineArray` alike. One that loops over the elements, or uses a `Sequence` or `Collection` member, takes the collection `borrowing`. A function can't return a span, since that takes `@_lifetime`, which is outside the language.
- **A span is bound where it is used**: to a `let` before a loop runs over it, and a mutable span to a `var` before it is written through. A loop over a local collection's elements, and a single `xs[i]`, which already writes in place, stay as they are.

```swift
func sum(_ values: borrowing Span<Int>) -> Int {
    var total = 0
    for i in values.indices { total += values[i] }
    return total
}

sum(array.span)
```

**Unsafe pointers appear only in calls to a C API, LLVM's or the operating system's**: an out-parameter the call fills, a buffer held inside the narrowest `withUnsafe…` closure, or, held the same way, the context a call that starts a thread hands to it.
