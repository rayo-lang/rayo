# Moving values out

[01 · Values and ownership](../01-values-and-ownership.md)

A move hands a value to a new owner and leaves its old place without that value. `consume place` writes one, wherever a value goes: an argument, an initializer, an assignment, a `return` and every other position move a place only where they write `consume` ([References](references.md#places-given-to-a-position)). Three cases take a value from a place with nothing written:

- a `consuming` method's receiver, since the method's declaration says it takes `self` ([Parameters](parameters.md#parameters));
- a `[move x]` capture, since the capture list says it moves ([05](../05-protocols-generics-and-closures/functions-and-closures.md#unscoped-closures-closuref));
- any position given a part of a temporary, such as `makeHolder().items`, since the temporary dies with its statement ([References](references.md#unmarked-places)).

Two kinds of value are exceptions, since taking one makes a new value and leaves the place as it was:

- a value of an implicitly copyable type, which every position and a `consuming` receiver copy, though a `[move x]` capture moves it ([Implicit copies](moves-copies-destruction.md#implicit-copies));
- a copyable `const` ([below](#constants)).

**`consume place` writes a move as an expression.** Moving a place's value out, implicitly or this way, is **consuming** the place. `consume` gives a parameter that owns its argument a place's value, as `give` takes below, and gives a `let` or `var` one to own, as `kept` does. `&` and `mutable` borrow a place instead, and leave its value where it is ([References](references.md#making-a-reference)).

```rayo
var loot = alloc List<Item>()
give(consume loot)                    // fine: 'loot' is a local that owns its list
var bag = alloc List<Item>()
let kept = consume bag                // 'kept' owns the list, and 'bag' holds no value
give(consume player.inventory)        // error if 'player' is a 'mutable &Player' parameter: the caller still owns it
let old = replace(mutable player.inventory, with: alloc List())     // the way to take it: leave a value behind
```

## What can be moved from

**Only code that owns a place may move from it**, implicitly or with `consume`. No borrow of that place may be live, and no scoped value may depend on it: a move is a mutable access ([The law of exclusivity](exclusivity.md#the-law-of-exclusivity)). These places can be moved from:

- a local that owns its value: a `let` or `var`, such as one that holds a mutable reference to an `SoA` column ([Bindings](bindings.md#bindings-that-own-a-value));
- a parameter that owns its argument, and an owned capture inside a `consuming` closure;
- a temporary, such as a call result passed to a parameter that owns it;
- a field of one of those, through stored fields only, named or reached by reflection ([09](../09-compile-time/reflection.md#what-reflection-can-read)), when no type along the path declares a `deinit`, since a `deinit` takes the whole value;
- a stored field of `self`, or a part of an enum `self`'s payload through a pattern of `when consume self`, in that type's own `deinit`.

**The condition on a field covers a temporary's fields and an enum's payload**, and a `when` name takes an enum's payload under the same condition ([`for` and `when` names](bindings.md#for-and-when-names)):

```rayo
take(makeHolder().items)        // a part of a temporary, so no mark: moves 'items' out, an error when makeHolder()'s type has a deinit
```

These moves leave the rest of the value to be destroyed:

- **Moving a field out of a temporary**, as above, destroys the other fields at the end of the statement.
- **A `deinit` that consumes some fields and parts leaves the rest to be destroyed after it**, last declared first.

**`self` in a `deinit` is a `let` that owns its value.** The body reads it, calls its plain methods and moves its parts out, and changes nothing in it. To change a part while it cleans up, the body moves the part into a `var` first:

```rayo
deinit {
    var rest = consume items       // 'items.removeAll()' would change a 'let'
    rest.removeAll()
}
```

It never moves `self` as a whole, whether by `consume self` or by a call of a `consuming` method, since that would destroy the value a second time.

**A `consuming` method can't skip its type's `deinit`**, which runs as the method's `self` is destroyed. So a method that does the work of the `deinit` itself leaves `self` with nothing for it to do. It may say so in a field that the `deinit` reads, as `close()` does below, or put another value in the place of the one it takes, as `intoItems()` does:

```rayo
struct File(let raw: CInt, var isOpen: Bool) {
    deinit { if isOpen { closeRaw(raw) } }
}
extension File {
    consuming func close() -> Void!IoError { … }    // closes the file and sets 'isOpen' to false, so the deinit doesn't close it again
}
extension Bag {
    consuming func intoItems() -> List<T> {
        replace(mutable items, with: alloc List())  // Bag's deinit then finds an empty list
    }
}
```

**After a field is consumed, the whole value can't be used or passed until the field is assigned again.** If the scope ends first, by any exit or by a panic's unwind, the fields still held are destroyed one by one, last declared first ([Destruction by unwinding](moves-copies-destruction.md#destruction-by-unwinding)).

**Only a place that holds the rest of its value has a field or an element assigned.** A place that holds no value, or maybe holds one, is given a whole value, made by an initializer, so no value is ever half-built ([04](../04-types/structs.md#initializers)). So an inline array that holds no value is made whole, by a literal or an initializer, before any element is assigned ([04](../04-types/collections.md#tuples-ranges-and-arrays)):

```rayo
var slots: [4 of Int]
slots[0] = 1                       // error: 'slots' holds no value yet
slots = .init(repeating: 0)
slots[0] = 1                       // fine: 'slots' holds all four elements
```

**Nothing else can be consumed.** So none of these can:

- a global, `const`s included;
- a borrowing binding, such as a `ref let`, a `ref var`, or a `&T` or `mutable &T` parameter;
- an owned capture outside a `consuming` closure, since only a `consuming` closure runs at most once ([05](../05-protocols-generics-and-closures/functions-and-closures.md#closure-kinds));
- an inline array's element, at any index, whether or not the index is known when the program is checked ([04](../04-types/collections.md#inline-array-elements));
- a place reached through a reference, a weak pointer, an accessor or a subscript, such as a `List`'s element.

**The alternatives leave a value in the place:**

- `copy place` and `alloc place.clone()` leave it as it was, and so does an implicit copy of an implicitly copyable value ([Implicit copies](moves-copies-destruction.md#implicit-copies));
- through a mutable reference, `replace(mutable place, with: new)`, `swap(mutable a, mutable b)` or a type's own `take()`, such as `Optional.take()` and `List.take()`, leave a value behind.

So such a place always holds a value, across a `throw`, an early return, an `await` and a panic too, a panic in the `deinit` of a value it overwrites included ([Destruction](moves-copies-destruction.md#destruction)). A caller, an alias, a later `deinit` or a `recover` closure that reaches it finds one there ([10](../10-errors-and-safety/panics.md#catching-a-panic-catchpanic)).

## Constants

**A `const` that reaches run time is a place in read-only data that lives as long as the program** ([09](../09-compile-time/constants-and-conditions.md#consts-that-reach-run-time)). A view of it is static storage, which any function may return.

**A `const` of a copyable type is taken without `copy`**, as a new value each time, whether or not the type is implicitly copyable. So a `let` or `var` declared from one gets a new value, which it owns. A `const` of a move-only type can only be borrowed or cloned, so `&` borrows the const itself, and a `let` of one takes `alloc` and `.clone()`.

```rayo
const maxLives = 3

var lives = maxLives               // a new Int, with no 'copy' written
```

**A static stored member is a global or a `const` in its type's namespace**, and is taken as either is. So `Vec3.zero`, whether a copyable `static const` or a computed property, is taken with no `copy`, as in `Enemy(pos: .zero, hp: 100)`.

## Places that hold no value

**A binding declared without a value holds none until it is assigned.** A `let` is assigned at most once on each path.

```rayo
let lo: Float, hi: Float           // no values yet
lo = 0                             // each let is assigned once
hi = 1
```

**A place that holds a value on only some paths is maybe-initialized where the paths join.** A **maybe-initialized** place can't be used until it is assigned again, which the compiler proves statically.

**At scope end, a panic's unwind included, and when a new value is assigned, the old value is destroyed exactly when there is one.** A partly moved value is tracked per field. An assignment stores its new value before it destroys the old one ([Destruction](moves-copies-destruction.md#destruction)).

**A closure that captures a place exclusively may give it its value**, when the place holds no value, or maybe holds one, and the closure's body assigns it before any other use on every path.

- **The capture carries whether the place holds a value.** An assignment destroys an old value only if there is one. So a `mutating` closure called twice destroys the first value when it assigns the second.
- **A `let` is given its value this way only by a `consuming` closure**, which runs at most once.
- **After the closure's last use, the place is maybe-initialized** in the enclosing function, since the closure may never have been called.
- **`catchPanic`'s two closures share one record** of whether such a place holds a value, since the body may assign it before it panics. So inside the `recover` closure, a place that held no value at the call is maybe-initialized, and a `let` may be given its value by only one of the two ([10](../10-errors-and-safety/panics.md#catching-a-panic-catchpanic)).
