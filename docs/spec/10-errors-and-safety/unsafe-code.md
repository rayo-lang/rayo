# Unsafe code

[10 · Errors and safety](../10-errors-and-safety.md)

Safe Rayo code relies on the compiler to check its memory guarantees. Some operations, including raw pointer access and C calls, cannot be verified from their types alone. `unsafe` marks where code takes responsibility for those guarantees.

```rayo
unsafe {
    let p: *Particle = ptr(to: mutable particles[0])
    p[3].pos = .zero
    _ = memcpy(dst, src, n)                                         // C's memcpy returns 'dst', dropped here
}
let now = unsafe plat.time_seconds()                                // one expression

unsafe func blit(_ dst: *UInt8, _ src: *UInt8, _ n: UInt) { ... }   // callers need unsafe too
```

**An `unsafe` block marks code whose correctness the compiler takes on trust.** Checks stay as they are inside it, and `unchecked { }` turns them off ([`unchecked` blocks](checks-and-build-modes.md#unchecked-blocks)).

**An `unsafe` block covers all the code written inside it, including the bodies of closure literals there.** `unsafe` before an expression is an `unsafe` block around its operand, as the precedence table of 12 binds it ([12](../12-grammar/constructs.md#expressions)):

```rayo
let sum = unsafe a.pointee + b.pointee      // error: 'unsafe' covers only a.pointee, and b.pointee needs it too
let total = unsafe (a.pointee + b.pointee)  // covers both reads
```

**The body of an `unsafe func` isn't an `unsafe` block.** It writes `unsafe` where it needs it, as any function does.

## What needs `unsafe`

**These operations need `unsafe`, since the compiler takes their correctness on trust:**

- dereferencing a raw pointer, offsetting one with `advanced(by:)` or `p[i]`, and converting an integer to a pointer ([below](#raw-pointers));
- taking an address with `ptr(to:)` ([below](#taking-an-address));
- the raw-memory operations ([below](#raw-memory)), and resizing or freeing a raw allocation ([below](#raw-allocations));
- calls into C, since a header can't say that a pointer outlives the call, or that a buffer holds `n` elements ([08](../08-c-interop/imports-and-declarations.md#calling-imported-functions));
- calls through `@c` pointers, since the type can't tell a Rayo function from a C one ([05](../05-protocols-generics-and-closures/functions-and-closures.md#c-function-pointers)), and calls to `unsafe` functions;
- using a field or property declared `unsafe`, which `unsafe` code trusts, such as a run's `baseAddress` ([04](../04-types/collections.md#runs-of-elements)), whether by name, through reflection or as a `SoA` column;
- accessing a bare global `var` ([07](../07-concurrency/global-state.md#global-state)) or an imported C variable ([08](../08-c-interop/imports-and-declarations.md#what-imports-as-what)), since every thread can reach it;
- converting a function to a `@c` type by C representations alone ([05](../05-protocols-generics-and-closures/functions-and-closures.md#c-function-pointers));
- reading a union member where 04 requires it, since what another member's write left there may not be a valid value of it ([04](../04-types/enums.md#untagged-unions)).

**No `unsafe` call is hidden**, so every promise that `unsafe` code makes is made at a visible `unsafe` site.

- **An `unsafe` declaration** is used only inside `unsafe`, or through an `unsafe` function type, an `unsafe` requirement or a `: unsafe P` conformance. That holds for an `unsafe` declaration of any kind: a function, an initializer, an operator, a subscript or an accessor.
- **An imported or `extern(c)` function** is an `unsafe` function, so it is used only inside `unsafe`, or through an `unsafe` function type or a `@c` pointer, whose calls need `unsafe` ([05](../05-protocols-generics-and-closures/functions-and-closures.md#c-function-pointers)).

So a call the language makes on the code's behalf is allowed only where the call written out would be. Examples are a `@converts` initializer under `try` ([Propagating errors with `try`](typed-errors.md#propagating-errors-with-try)), and the `==` of an expression pattern ([04](../04-types/enums.md#matching-with-when-and-choosing-with-if)).

**The one exception is an interned literal's `unsafe` `init(internedLiteral:)`**, which the build calls for a literal with no `unsafe` written. Its promise is that the entry is the one the build bound for that literal, and the build itself supplies that entry, so the call carries the promise and the code makes none ([04](../04-types/collections.md#interned-literals)).

## Raw pointers

**`*T` is a non-null raw pointer to a `T` of a sized type or an `@opaque` one, never an unsized one** ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#type-parameters-stand-for-sized-types)). `*T?` is nullable, with the same size and ABI as a C pointer, since its `nil` is the null pointer ([04](../04-types/enums.md#optionals)). Each is one address, the pointer C sees, as wide as the target's pointer width, 16, 32 or 64 bits ([11](../11-compilation-model.md#what-a-target-must-provide)). Both are implicitly copyable, since each is one machine value, so taking one from a place copies it with no `copy` written ([01](../01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)).

**An unsized value at an address is reached through a reference, never a raw pointer.** One address can't say how many elements lie there or what type the value has, so `unsafe` code builds a `&[T]` from a `*T` and a count, as `&p[0..<n]` does (below). A run's own address is its `unsafe` `baseAddress` ([04](../04-types/collections.md#runs-of-elements)).

**Raw pointers follow these rules:**

- **Untyped pointers.** `*Void` points at memory of no stated type, and `p.cast(to: U.self)` converts between pointer types, to a `U` of a sized type or an `@opaque` one.
- **Integers.** A pointer and a `UInt` have the same size, so each converts to the other as a bit cast does ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)). `UInt(bitPattern: p)`, for a `p` of type `*T` or `*T?`, is safe, with `nil` giving 0, though it can't run at compile time ([09](../09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const)). The reverse, `*T?(bitPattern: c)` of a `UInt`, is `unsafe`.
- **Reading and offsetting.** `p.pointee` is the `T` at `p`, and `p.advanced(by: n)`, for an `Int` `n`, is the pointer `n` times `T`'s size further on, or back for a negative `n`. `p[i]` takes a `UInt`, as an array's index does, and is the place `p.advanced(by: Int(i)).pointee`. They need a `T` whose size is known and nonzero. So `*Void` and a pointer to an `@opaque` type have none of them, nor `p.distance(to: q)` (below), and byte offsets go through `p.cast(to: UInt8.self)`.
- **Comparison.** `p == q` and `p != q` tell whether two pointers to one type hold the same address. Pointers have no `<`, so code that orders two pointers into one allocation compares `p.distance(to: q)` with 0.
- **Runs.** `p[a..<b]` is the run of `T`s from `p[a]` up to, not including, `p[b]`, a `[T]` place with a `borrow` and a `mutate`, under the same condition on `T`. So `&p[0..<n]` makes a `&[T]` of the `n` elements at `p`, and `mutable p[0..<n]` a `mutable &[T]`. A reference made through a raw pointer carries no dependency the compiler can check, so the code that makes one keeps the promises below for as long as it is used ([Values, views and threads](#values-views-and-threads)).
- **Alignment.** Every type's size is a multiple of its alignment, so consecutive values stay aligned.
- **Alignment and distance queries.** `p.isAligned(to: n)` tells whether `p`'s address is a multiple of `n`, a power of two, and `p.alignedUp(to: n)` is the first pointer at or after `p` whose address is one. `p.distance(to: q)` is how many `T`s lie from `p` to `q`, as an `Int`.

**`p.distance(to: q)` is the byte distance from `p` to `q` divided by `T`'s size**, so it follows these rules:

- it needs a `T` whose size is known and nonzero, as `p.advanced(by: n)` does;
- a distance that isn't a multiple of that size rounds toward zero;
- a distance that overflows `Int` panics where overflow checks are on, and wraps where they are off, as integer arithmetic does ([04](../04-types/numbers-and-math.md#integer-overflow-division-and-shifts)).

**None of the queries exposes an address** (below): a pointer rebuilt from `p`'s address plus `p.distance(to: q)` reaches `q`'s allocation only when an earlier conversion exposed that allocation. They run at compile time too, where turning a pointer into an integer can't ([09](../09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const)), in the cases where each gives the same answer at run time:

- an alignment query, for an `n` up to the alignment of the allocation `p` points into, which freezing keeps ([09](../09-compile-time/constants-and-conditions.md#consts-that-reach-run-time)). That allocation is the compile-time heap allocation, or other lasting storage, that freezing copies or keeps, never a part of it that an allocator hands out;
- `p.distance(to: q)`, for two pointers into one such allocation, whose offsets freezing keeps.

Any other use of them can't run at compile time. So an allocator aligns with these queries, never with `UInt(bitPattern:)`, and still runs in the compiler.

## What `unsafe` code upholds

**`unsafe` code keeps the rules of this section.** They are the invariants that make safe code free of undefined behavior, stated for `unsafe` code. Safe code keeps them by the rules of the other chapters, and relies on `unsafe` code and C keeping them too.

The rules say what an allocation is, what each access through a raw pointer must satisfy, and what the values and views that `unsafe` code leaves behind promise to the code that uses them.

### Allocations

**Bounds and liveness are judged per allocation.** An **allocation** is one block of storage, which accesses stay inside and which is live or freed as a whole. It is one of these:

- storage that Rayo gave out from an allocator;
- the storage of a local, a temporary or a global, each one allocation;
- memory that C, the platform or a device provides, for as long as its provider keeps it.

**When an allocation is live:**

- **One from an allocator** is live until it is freed, by its owner or by a reset or an unregistration ([06](../06-memory-and-allocators/arena-safety.md#what-a-reset-does)).
- **A local's or a temporary's** keeps one address, whatever moves into or out of it. It is live from the declaration or the creation to the end of its scope or full statement ([02](../02-views-and-dependencies/dependency-projection-and-results.md#temporaries)).
- **A `Closure`'s inline captures and a task's locals**, which its state holds across an `await` ([07](../07-concurrency/tasks.md#semantics)), are the exception to keeping one address. They move with the value that holds them, so a pointer into them reaches what it pointed at only until that value next moves.

### Raw accesses

**An access through a raw pointer must satisfy each of these, and breaking any of them is undefined behavior.** Together they say where the access may land, what it must find there, how much it may write, and how it is ordered against other threads:

- **In bounds.** `p.advanced(by: n)` stays inside the allocation `p` was derived from, or one past its end. An access lies wholly inside that allocation while it is live, so nothing it reads or writes has been freed or reused.
- **Aligned.** The address is a multiple of `T`'s alignment, since a misaligned load or store faults on some targets ([04](../04-types/structs.md#packed-structs-and-under-aligned-places)).
- **Valid.** A read as `T` finds a valid `T` there. What is valid depends on the type:
    - for a padding-free `Pod` type ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)), any initialized bytes;
    - for any other type, a bit pattern that is one of its values, such as a write of a `T` leaves;
    - for a type whose primary initializer or a field is `unsafe` or `private`, only the values its initializers could produce ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)). Such a type may guard an invariant, such as a `Handle`'s generation that is never 0, and bytes must not forge a value that breaks it ([03](../03-handles-and-objects.md#pools-and-handles)). So a `String`, or the `Text` that a `&Text` refers to, `static` or not, holds whole UTF-8 sequences ([04](../04-types/collections.md#strings)).
- **Whole.** Storing a whole `T` may write every byte of it, padding included. So may any write to a `T` through a mutable reference, such as a `mutable &T` argument, a `ref var` or an element of a `mutable &[T]`. A struct whose tail padding holds other data is never stored whole or lent in those ways, since such a write could overwrite the data in its padding. Its fields are written one by one, each through its own place, such as `p.pointee.len`. A `TrailingArray`'s header can be such a struct, and so can an imported struct whose flexible array member's elements share its tail padding ([04](../04-types/data-layout.md#a-header-and-trailing-elements-trailingarray)).
- **Race-free.** Two accesses to the same bytes on different threads, at least one of them a write, are ordered by synchronization ([07](../07-concurrency/synchronization.md#atomics-and-locks)). This doesn't apply when both are atomic accesses of the same size at the same address. Atomic accesses that overlap in any other way count as non-atomic here.
- **Exposed.** A pointer converted from an integer reaches only memory whose address was exposed:
    - an allocation whose address an earlier pointer-to-integer conversion exposed;
    - memory that Rayo didn't allocate, such as a device register at a fixed address, or a buffer whose address C passes as an integer.

**Raw accesses respect borrows and views.** `unsafe` code reads a place only where Rayo code could. It writes a place, moves its value out, as `p.move()` does, or destroys the value in it, only where Rayo code with exclusive access could. These rules apply the law of exclusivity ([01](../01-values-and-ownership/exclusivity.md#the-law-of-exclusivity)) to raw accesses:

- **Under a mutable access.** While a mutable reference, a `ref var` or another mutable view is live, nothing touches the places it reaches except through it. So two `mutable &[T]`s made from one pointer never overlap while both are live, since one could write what the other still reads ([02](../02-views-and-dependencies/dependency-projection-and-results.md#mutable-views)).
- **Under a borrow.** While a shared reference, a `ref let` or another shared view is live, nothing writes, moves out of or destroys the places it reads. The exception is the places inside a `Synchronized` value, which its own operations may write, move out of or destroy. Any other write could free what the borrow still reads, as appending to a `String` may move its text and free the buffer a view of it reads.
- **Under narrowing.** While a place is narrowed, nothing makes it `nil` except the code that narrowed it, through one of the events that end the narrowing ([04](../04-types/enums.md#narrowing)). That code uses the payload without checking again.
- **Immutable memory.** Nothing writes memory that Rayo treats as immutable: read-only data, which holds every `const`'s frozen data, and a `Frozen` value behind a `Shared` or a `LocalShared`. Rayo reads such memory without a mark ([08](../08-c-interop/c-contract-and-embedding.md#what-c-must-uphold)). Nothing writes memory that its provider made read-only either, such as a C object defined `const`, a string literal's bytes or a page mapped read-only.

**An assignment through a mutable view destroys the old value while the view is live**, since it stores the new value first ([01](../01-values-and-ownership/moves-copies-destruction.md#destruction)). So the `deinit` it runs never reaches the assigned place through a raw pointer. That holds for `self = …` in a `mutating` method too. Where no view of the place is live, as when the code assigns to `p.pointee` or to a `var` that nothing borrows, the `deinit` finds the new value there:

```rayo
struct Watch(var id: Int, var home: *Int) {     // 'home' points to the 'id' of the place that holds the value
    deinit { print(unsafe home.pointee) }
}
func renew(_ w: mutable &Watch) {
    w = Watch(id: 2, home: w.home)              // undefined behavior: the 'deinit' reads 'w.id' while 'w' is live
}

var watch = Watch(id: 1, home: start)
unsafe { watch.home = ptr(to: mutable watch.id) }
watch = Watch(id: 2, home: watch.home)          // the old value's 'deinit' prints 2
```

**A live `&T` or `mutable &T` parameter counts as a shared or mutable borrow of its argument's place.** The compiler may assume that neither kind is aliased. It may also pass a `&T` argument as a copy of its bits, so the callee may see a copy rather than the caller's place ([01](../01-values-and-ownership/parameters.md#borrowed-arguments)).

**The views `unsafe` code makes keep the promises that 02 states for dependencies** ([02](../02-views-and-dependencies.md#dependencies)). The compiler sees names, not memory, so a view's dependency set is all it knows of which places the view reaches.

### Values, views and threads

**These rules cover the values, views and threads that `unsafe` code hands on to other code:**

- **Places hold valid values.** Whenever Rayo code may next read, lend or destroy a place as `T`, it holds a valid `T`. So a write through a pointer of another type leaves one there. A place that `p.move()` or `p.deinitialize()` emptied is initialized again before its owner uses or destroys it, a panic's unwind included ([below](#panics-in-unsafe-code)). Otherwise the owner would use or destroy a value that has moved out or been destroyed already.
- **Views reach live, aligned, valid places.** This holds for a reference or other view that `unsafe` code makes from a raw pointer, such as `&p.pointee` or `mutable p[0..<n]`, and for one it passes on as an argument. For as long as such a view lives, its places lie inside one live allocation, and each is aligned for its type and holds a valid value. A mutable reference's places are also writable. A `&[T]` or `mutable &[T]` reaches its `count` consecutive places. Safe code reads and writes them with aligned accesses.
- **A move-only value has one owner.** Its bytes stand for one value. After they are copied to a second place, only one of the two is used or destroyed as that type again, as `p.move()` leaves only the destination. That holds wherever the code can panic too, since the unwind destroys the places it finds. Two places standing for it would be two owners of what it holds, two mutable aliases, or a guard that unlocks twice.
- **Values that aren't `Sendable` stay on their thread.** Such a value is used, lent and destroyed only on the thread whose code made it, or, for a thread-bound object, on its home thread ([07](../07-concurrency/race-freedom-and-sendable.md#what-may-cross-threads-sendable)). That holds whatever `unsafe` code or C passes it through, since only on that thread do exclusivity and the dynamic tier check all of its aliases ([07](../07-concurrency/race-freedom-and-sendable.md#why-safe-code-cant-race)). A value that only the raw pointers it holds keep from being `Sendable` may cross, and each access through those pointers follows the rules on raw accesses ([above](#raw-accesses)).

### Panics in `unsafe` code

**Wherever `unsafe` code can panic, each of these holds a valid value**, since code may reach it before the `unsafe` code could finish its work:

- every place the unwind may destroy, as a scope's end would ([Panics](panics.md#unwinding));
- everything that a recovery point's `recover` closure, or code after the recovery point, can reach ([Panics](panics.md#catching-a-panic-catchpanic));
- everything that other threads can reach, such as a queue's links or a lock's word, since they go on running.

**So a value that counts its parts counts a part only once it is there.** This `Buffer` destroys its first `count` slots, so a slot it counts must hold a `T` whenever something can panic. Its fields are `unsafe`, so only `unsafe` code can break that:

```rayo
struct Buffer<T>(unsafe let storage: *T, unsafe var count: UInt, unsafe let capacity: UInt) {
    deinit { unsafe { storage.deinitialize(count: count) } }   // destroys the first 'count' slots
    mutating func push(_ make: () -> T) {
        unsafe {
            precondition(count < capacity, "buffer full")
            count += 1                                          // unsound: if make() panics, a counted slot holds no T
            storage.advanced(by: Int(count - 1)).initialize(to: make())
        }
    }
}
```

If `make()` panics, the unwind destroys the buffer, or a `recover` closure reads it, and either finds a counted slot with no `T` in it. Updating `count` last fixes it:

```rayo
            storage.advanced(by: Int(count)).initialize(to: make())
            count += 1                                          // sound: the slot holds a T before it is counted
```

**A property's accessors are calls, each a point that can panic like any other** ([Panics](panics.md#unwinding)). A place property's accessor runs nothing once it has handed out its place, so a panic while the caller uses the place can't stop it halfway. A value property's change is different: a panic between its `get` and its `set` destroys the copy and never calls `set` ([02](../02-views-and-dependencies/place-and-value-properties.md#panics-during-a-change)). So a `get` never takes a value out of storage for its `set` to put back:

```rayo
subscript(i: UInt) -> T {
    get { unsafe storage.advanced(by: Int(i)).move() }       // unsound: a read, or a panic before set, leaves slot i empty
    set { unsafe storage.advanced(by: Int(i)).initialize(to: consume newValue) }
}
subscript(i: UInt) -> T {
    borrow { unsafe &storage[i] }                            // sound: hands out slot i itself, which stays full
    mutate { unsafe mutable storage[i] }
}
```

**Work lent to other threads ends before the borrows it was lent.** A library that lends work to other threads, as a parallel loop does, waits for that work to finish before its lending call ends, whether the call returns or unwinds. Otherwise the other threads would go on using borrows that the unwind ended ([07](../07-concurrency/thread-work.md#lending-work-to-other-threads)).

## Aliasing and skipped `deinit`s

Two more facts are part of the boundary between `unsafe` and safe code:

**Memory has no declared type.** A raw pointer of any type may alias memory also reached as another type, and `unsafe` code may rely on that.

**A `deinit` may never run, and `unsafe` code allows for that.** Destroying a stale value skips its elements' `deinit`s ([06](../06-memory-and-allocators/arena-safety.md#stale-values-and-the-deinits-a-reset-runs)). That holds when an unwind destroys it too, and a program that ends at once runs no `deinit` at all ([Panics](panics.md#what-ends-the-program)). So `unsafe` code stays sound when a value it hands out, a guard included, is never destroyed. A guard left in a stale container, for one, keeps its lock held, and moving or destroying that lock stays sound ([07](../07-concurrency/synchronization.md#the-synchronized-contract)).

## Taking an address

**`ptr(to:)` returns the address of a place**, in two forms: one for a place lent to it with `mutable`, and a shared form for a place lent shared.

```rayo
unsafe func ptr<T>(to place: mutable &T) -> *T    // the form for a place lent for change
let p = unsafe ptr(to: mutable particles[0])      // the address of particles[0], lent for change
let q = unsafe ptr(to: particles[0])              // the shared form: the address of a place it borrows
```

- **Builtin.** It is builtin, and the argument chooses the form: `mutable` lends the place for change, and a place given as it is, or with `&`, is lent shared ([05](../05-protocols-generics-and-closures/implicit-conversions.md#places-lent-where-a-reference-is-expected)).
- **Sized places.** The place's type binds `T`, so it is sized, as a raw pointer's target is ([above](#raw-pointers)). So `ptr(to: hits.span)` is a compile error, and a run's address is its `baseAddress`.
- **Never a function value.** It converts to no function type or `Closure` and binds no `some F`, so every call of it is direct.
- **The caller's place.** Its argument, of either form, is always the caller's place, never a copy, since its result is that place's address ([01](../01-values-and-ownership/parameters.md#borrowed-arguments)).
- **A short access.** The access ends with the call, since a raw pointer is unscoped.

**The place must be storage that a view could outlive:** a variable, a stored field or element, or a place property's place ([02](../02-views-and-dependencies/place-and-value-properties.md#the-place-lies-in-its-sources)). Passing a value property or an under-aligned place ([04](../04-types/structs.md#packed-structs-and-under-aligned-places)) is a compile error, since either reaches the call only as a temporary the call would outlive. An under-aligned field's address is its enclosing place's plus `field.offset` ([09](../09-compile-time/reflection.md#what-reflection-can-read)).

**An object's value or a thread-local qualifies, but no mark guards later uses of its address.** The dynamic access the call takes ends with the call. Later uses of the address keep the rules on raw accesses ([above](#raw-accesses)). They stay in bounds only while the object, or the thread's copy, lives.

## Raw memory

**The raw-memory operations put a value in, take it out, or destroy it in place:**

- `p.initialize(to: v)` moves `v` into uninitialized memory without running a `deinit` on what was there.
- `p.move()` moves the value out and leaves the memory uninitialized.
- `p.deinitialize()` destroys the value in place, running its `deinit` and its fields'. `p.deinitialize(count: n)` does so for `n` values. When one of their `deinit`s panics, it still destroys the rest before the panic unwinds out of it, as an unwind destroys the rest of a value ([Panics](panics.md#unwinding)).

Plain assignment through `p.pointee` assumes initialized memory, and replaces the old value as an assignment to any place does: the new value is stored before the old one is destroyed ([01](../01-values-and-ownership/moves-copies-destruction.md#destruction)).

## Raw allocations

**`allocator.allocateRaw(bytes:align:)` returns a `RawAllocation`, or `nil` when the allocator can't make it.** A `RawAllocation` is a copyable record of these:

- the address, an `unsafe` field, so safe code never sees it;
- the size and the alignment;
- the allocator word ([06](../06-memory-and-allocators/allocator-implementations.md#how-values-record-their-allocator)).

**Resizing and freeing:**

- `reallocateRaw(_:bytes:)` resizes one, keeping its first bytes up to the smaller size, and returns the updated record. It returns `nil` when the allocator can't make the new size, which leaves the old allocation live and unchanged.
- `freeRaw(_:)` gives one back.

**`reallocateRaw` and `freeRaw` are `unsafe`, and reach the allocator through the record's word.** Their caller promises that the word names the allocator they are called on, and that the allocation is still live. After `freeRaw`, the caller uses nothing at the old address. After a `reallocateRaw` that succeeds, it uses the allocation only through the record that call returned. So a second copy of a record isn't as good as the first, and a `RawAllocation`, though copyable, isn't implicitly copyable: each copy of one is written ([01](../01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)).

**An `unsafe` core, an owning container that user `unsafe` code builds on raw allocations, checks the word before it touches the storage.** It stores the word next to its pointer. It checks the word at every open, each access that reaches the storage ([06](../06-memory-and-allocators/arena-safety.md#opening-an-owning-value-checks-it)), before it reads, writes or frees there. The check is made at the open, since a reset can't find the values it invalidates, which may be anywhere. `word.isLive` makes that check without panicking, so the core can refuse a stale buffer instead of reading reused memory.

## Hardware access

**These operations serve hardware access and code that interrupts a thread:**

- `volatileLoad(p)` and `volatileStore(p, v)`, for a `T` of 1, 2, 4 or 8 bytes, are each performed exactly once, at `T`'s width, and in program order with the thread's other volatile accesses. They are never merged, split or removed. An 8-byte one is a compile error where `target.pointerBitWidth` is 32 ([09](../09-compile-time/constants-and-conditions.md#static-if-and-conditional-compilation)), since such a target can't promise one 8-byte access, whatever its atomics: a device would see two halves apart.
- `fence(_:)`, given `.acquire`, `.release`, `.acqRel` or `.seqCst`, is a memory fence of that ordering ([07](../07-concurrency/synchronization.md#atomics-and-locks)).
- `compilerFence(_:)` orders the thread's accesses only against code interrupting that same thread, such as a signal handler.

## `@safe` modules

**A module the build declares `@safe` ([09](../09-compile-time/attributes-and-runtime-data.md#what-a-build-declares)) is restricted to the safe subset.** Every construct whose correctness the compiler takes on trust is an error anywhere in it. It can still call safe wrappers that other modules built with `unsafe`. So it makes no promise of its own, and is sound given the modules it calls.

**A `@safe` module rejects:**

- `unsafe` blocks, expressions and functions;
- the unverified promises ([below](#unverified-promises)): `unsafe` conformances, `@pod`, `@export` functions, `import(c)` config blocks and `extern(c) func` declarations;
- `unchecked` blocks ([`unchecked` blocks](checks-and-build-modes.md#unchecked-blocks)).

### Unverified promises

**The unverified promises are these, each taken on trust:**

- **`@pod`** states that every bit pattern of a struct or union is valid ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)). It waives the visibility and `unsafe` conditions, which keep bytes from forging a value whose invariant a type guards.
- **`@export` on a function** is a promise about its C name and callers ([08](../08-c-interop/calling-rayo-from-c.md#calling-rayo-from-c)).
- **A conformance to an `unsafe protocol`** is a contract the compiler can't check ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#conformances)). An **unsafe protocol** is one declared with `unsafe protocol`. A conformance the compiler derives itself, such as `Frozen` for a type with no interior mutability, or `Sendable` for a type whose fields are all `Sendable`, is no promise. The language's own unsafe protocols are these:
    - `Sendable` and `Synchronized` ([07](../07-concurrency.md));
    - `Frozen`, `AllocatorImpl`, `ArenaImpl` and `WrapperImpl` ([06](../06-memory-and-allocators.md));
    - `PlainDeinit` ([02](../02-views-and-dependencies/dependency-lifetimes.md#when-destroying-a-value-counts-as-using-it)).
- **A conformance written `: unsafe P` for one of these reasons** is a promise too, since generic code reaches a witness with no `unsafe` in sight ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#conformances)):
    - a witness is an `unsafe` field, or a union member that isn't safe to read;
    - a witness is a static stored `var` that isn't `@threadlocal`, which also promises that its accesses never race;
    - a witness is an `unsafe` declaration meeting a safe requirement;
    - its derived `==` or `hash(into:)` reads such a field or member ([05](../05-protocols-generics-and-closures/operators.md#equality-and-ordering)).
- **A rule in an `import(c)` config block** is an assertion about the header's C: that `struct`, `union` or `enum S in "h"` names the type the header means by `S` ([08](../08-c-interop/imports-and-declarations.md#the-identity-of-an-imported-type)).
- **An `extern(c) func` declaration** is an assertion that a library or object file the build links defines a C function of that name and signature ([08](../08-c-interop/imports-and-declarations.md#declaring-c-functions)).
