# Projection, transitivity and call results

[02 · Views and dependencies](../02-views-and-dependencies.md#dependencies)

Dependencies begin where code makes a view of a place. They follow values derived from that view, including values returned by a function, so the caller can still tell what storage the result needs. The first three rules describe that path from the place to the result.

## Rule 1: Projection

**A view taken from a place depends on that place**, since the view reaches only that place's storage and what the place owns. So `&p` depends on `p` shared, and `mutable p` depends on it exclusively ([01](../01-values-and-ownership/references.md#making-a-reference)). A place property's place, such as `pool[h]` or `list[i]`, is part of the places it lies in, so a view of it depends on those, whatever its type ([Place and value properties](place-and-value-properties.md#what-a-place-depends-on)). A view that a call returns, such as `items.enumerated()` or what a `get` returns, depends on the place by rule 3, since a call returns a value instead of handing out a place ([below](#rule-3-call-results)).

**What a view taken from a place depends on follows from what the place is reached through:** a shared reference, a place that owns its value or a mutable reference, or a value property's change.

**Through a shared reference, the place that holds the reference drops out.** A place reached through a shared reference `r`, such as `r.hp` or `r[i]`, lies in what `r` refers to. Nothing can change that place through `r`, and nothing it carries ends with `r`, since dropping a reference runs no code. So a view of it depends on what `r` carries, not on the place that holds `r`, as a reborrow `&r` does, since a copy of `r` would reach the same place ([01](../01-values-and-ownership/references.md#reborrowing)):

```rayo
let b = &rest[0]                         // in an iterator over a '&[T]': 'b' depends on what 'rest' refers to
rest = rest[1...]                        // fine while 'b' is live: 'b' doesn't depend on 'rest'
let t = Token(text: src[start..<pos])    // in a lexer: depends on the text, not on the lexer's field
```

**A `get` or a place property declared `where return outlives self` drops `self` the same way**, so what it gives depends only on what `self` carries ([Staying valid after a parameter moves on: `outlives`](dependency-lifetimes.md#staying-valid-after-a-parameter-moves-on-outlives)). The compiler verifies the two facts that make this safe: nothing `self` carries can be changed through it, or end with it. Verification rejects an `outlives` clause for a view of data the type holds inline, such as a `[4 of Int]` field, which depends on `self` itself.

**Through a place that owns its value, or a mutable reference, a view depends on that place itself.** A place property whose source is `self` hands out a place that depends on `self` ([Place and value properties](place-and-value-properties.md#the-place-lies-in-its-sources)). A place reached through a mutable reference `m`, such as `m.hp`, depends on the place that holds `m`, as a reborrow of `m` does, and on what `m` carries ([01](../01-values-and-ownership/references.md#reborrowing)). A mutable reference can change what it refers to, so it never meets the condition that lets the place drop out ([Staying valid after a parameter moves on: `outlives`](dependency-lifetimes.md#staying-valid-after-a-parameter-moves-on-outlives)).

**Through a value property's change, a view depends on the access.** Such a change lends a copy that `get` returned, which `set` takes back when the access ends ([Value properties: `get` and `set`](place-and-value-properties.md#value-properties-get-and-set)). So a view of the copy depends on the **access**, which is held as rule 6 holds a dynamic access, and the copy stays as it was until the view's last use. The access is in the copy's own set, so it follows every value derived from it, even where the place drops out. It also keeps `self` and the subscript's arguments lent.

## Rule 2: Transitivity

**A value derived from a scoped value inherits that value's dependency set.** It reaches nothing the value it came from can't, so that value's set covers it. A copy or a sub-view inherits the set whole, so a copy of a shared reference carries what the reference carried, not the place it was copied from. A stored field or tuple element inherits that field's set, where the caller keeps one ([Naming a field](dependency-lifetimes.md#naming-a-field)), except a lock guard's, which depends on the guard ([Lock guards](dependency-lifetimes.md#lock-guards-are-released-on-the-thread-that-took-them)).

## Rule 3: Call results

**A scoped result depends on what the call was given.** Rule 3 tells the caller what a result borrows from the callee's signature, except for a local closure literal, whose body the caller sees ([below](#closure-calls)). A callee may return only what its caller lent it, by rule 5 ([Rule 5: The callee side](dependency-absorption-and-accesses.md#rule-5-the-callee-side)), so by default the result depends on all of that:

- on every argument given to a `&T` or `mutable &T` parameter, `self` included: both **the argument place and its dependency set**;
- on the sets of scoped arguments that the callee owns.

**The argument place of a `&T` or `mutable &T` parameter is the place the parameter names**, whether the argument is a place lent to it, a reborrow or a reference value ([01](../01-values-and-ownership/parameters.md#parameters)). Its set is what that reference carries, so a reborrow brings in the place it was made through only when that place holds a mutable reference ([01](../01-values-and-ownership/references.md#reborrowing)).

**An owned argument contributes only its set**, since its own storage belongs to the callee, which can't return a view of it (rule 5).

**A `mutable` argument's place is held exclusively, and a `&` one's shared.** Each set keeps its own kinds, so a view taken through a shared borrow of a `mutable &[T]`, such as a `&` argument of a struct that holds one, still holds what the reference holds exclusively.

**An error is part of the result**, since a function that can fail returns a `Result` ([10](../10-errors-and-safety/typed-errors.md#results)). So what a `try` propagates, and what a `catch` binds, depends on the arguments the same way.

### Closure calls

**Calling a closure is a call whose `self` is the closure**, so rule 3 applies to it as to a method. `self` is borrowed for a non-`mutating` closure, borrowed for change for a `mutating` one, and owned for a `consuming` one ([05](../05-protocols-generics-and-closures/functions-and-closures.md#closure-kinds)). A closure never lends out its owned captures (rule 5), so the result depends on the closure's dependency set: what it captures by reference, and what its owned captures carry.

```rayo
let get = { &src }
let v = get()                    // 'v' depends on 'src'
```

**Only a value whose type can hold a function value can depend on a closure's storage.** A function-typed argument depends on its closure's storage, as well as on what the closure carries ([05](../05-protocols-generics-and-closures/functions-and-closures.md#function-typed-values)). No call of a closure returns anything depending on its own storage (rule 5), and nothing else sees into it. So only a value holding the function value can reach the storage.

**The storage a function-typed argument views is a dependency of the call's result, or of an absorbing argument (rule 4), unless that value's type is sealed.** A **sealed** type is a concrete type in which nothing is one of these, at any depth of fields, elements, payloads, type arguments and the types references refer to:

- a function type, or a closure's concrete type;
- an interpolated literal's type ([04](../04-types/collections.md#strings));
- a `some P`, an existential reference such as `&any P` or `mutable &any P`, or an unscoped existential;
- a reference to a sized type, `&U` or `mutable &U`;
- a type parameter or an associated type.

Every other type is **unsealed**. Each item above is a closure or a function value, may stand for one, or is a way to view a shallow value's own bytes ([below](#shallow-values)). So no value of a sealed type can reach a closure's storage, or a shallow argument's own bytes.

**What the closure carries always flows.** So this compiles:

```rayo
alloc func names(_ t: &[Token]) -> List<&Text> {
    alloc t.map { $0.text }        // the list depends on the tokens 't' refers to, not on the literal
}
```

**A place captured exclusively ties the result to the closure**, since besides the result, only the closure reaches that place, and its next call may change or free it. Take a call that doesn't consume the closure, and returns a result depending on a place the closure captures exclusively: the place itself, not what it carries. The result then also depends, exclusively, on the function value and the storage it views, whatever the result's type, as a `mutating` method's result depends on `self`. So the next call conflicts while the result lives. The exemption for sealed types never removes this tie.

```rayo
var grow = { () -> &[Int] in buf.append(0); return buf.span }
let a = grow()
_ = grow()                       // error: 'grow' is borrowed by 'a' (used below)
print("\(a.count)")

var nextLine = { reader.readLine() }   // the same: each line it returns ties up 'nextLine'
```

**The tie also binds a call that is passed a `mutating` closure, or a new view of one, without consuming the closure itself.** Its result and absorbing arguments depend, exclusively, on that closure's storage whenever they may depend on a place the closure captures exclusively:

```rayo
func once(_ f: consuming () -> &[Int]) -> &[Int]

let b = once(mutable grow)       // consumes a new view of 'grow', not 'grow' itself
_ = grow()                       // error: 'grow' is borrowed by 'b' (used below)
print("\(b.count)")
```

**The tie follows what the caller can see:**

- **A local closure literal.** A local with no type annotation, initialized with a closure literal, has the literal's own anonymous type ([05](../05-protocols-generics-and-closures/functions-and-closures.md#closures-by-concrete-type-some-f)) and never holds another closure. So for a call on it, the compiler knows what the result depends on, and ties it only when that is an exclusively captured place. A tokenizer closure that advances a captured `pos` and returns references into a shared `src` hands out tokens that outlive the next call.
- **Everywhere else, the body is out of sight**, as in a local declared with a function type, a closure parameter, a stored or generic closure, a `some F`, or an element of a list of closures. There the tie applies to every call of a `mutating` function value, since it may carry an exclusive dependency.

So a function that takes a `mutating` closure can't hold one call's scoped result across a second call:

```rayo
func twice(_ f: mutable &(mutating () -> &[Int])) {
    let a = f()
    _ = f()                      // error: 'f' is borrowed by 'a' (used below)
    print("\(a.count)")
}
```

### Shallow values

**The shallow rule below spares a sealed result, or a sealed absorbing argument, from keeping a shallow argument's place borrowed**, since it can't reach the argument's own bytes. This lets a call lend a temporary, such as a key built for one lookup, and leave a result or an absorbing argument that is used after the statement. Otherwise that value would depend on a temporary that dies with the statement ([below](#temporaries)).

A copyable type that holds no inline array, at any depth, is **shallow**, scoped or not. A shallow value owns no heap memory, since no copyable type does ([01](../01-values-and-ownership/moves-copies-destruction.md#copyable-types)), and holds no elements it could lend. Shallow types include plain values and shared references:

- `Int`, a `Range` and `Vec3`;
- a `Simd` vector, whose lanes are never viewed ([04](../04-types/numbers-and-math.md#simd-and-math));
- a shared reference, such as `&T`, `&[T]`, `&Text` or `&any P`, whose own bytes are a pointer and what it needs to reach its referent ([01](../01-values-and-ownership/references.md#layout));
- a non-`mutating` function value;
- a `Token` of a `&Text` and an `Int`;
- tuples and `Optional`s of those.

**When a result or an absorbing argument has a sealed type, a shallow argument contributes only its dependency set**, not the argument place. Safe code can view a shallow value's own bytes only through one of these:

- a reference to the value or to a part of it, which is a reference to a sized type;
- an existential reference made from it;
- a closure capturing it by reference;
- an interpolated literal borrowing it.

**Only an unsealed type can hold any of these**, so a sealed result can't reach the argument's place.

**The rule holds whether the argument is a variable, a parameter or a temporary.** To such a result, an unscoped shallow argument contributes nothing. For example:

```rayo
struct Key(let text: &Text, let hash: UInt64)              // shallow: a reference and an integer
extension SymbolTable { func find(_ key: &Key) -> (&[Symbol])? }

let syms = symbols.find(Key(text: name, hash: h))          // the key dies with the statement; 'syms' depends on 'symbols' and 'name'
```

**A result that holds a reference to a sized type keeps depending on the argument place**, since it may refer into the argument's own bytes:

```rayo
func hpOf(_ e: &Enemy) -> &Float { e.hp }     // refers into the enemy it is given
let hp = hpOf(makeEnemy())                    // an error if 'hp' is used later: it refers into a temporary
```

**A value that holds an inline array, such as a matrix of four `Vec4` columns, can lend its elements.** So a result keeps depending on the argument place, as every result of an unsealed type does.

An owned function value is no absorbing argument ([Rule 4: Absorption](dependency-absorption-and-accesses.md#rule-4-absorption)), so the shallow rule never applies to it.

**In generic code, a type is shallow only if it is for every type argument its constraints allow**, since generic code is checked once for every type it may stand for. `&[T]` is. `T`, `T?`, `(T, Int)`, an associated type, and a struct whose fields a `static if` or `static for` generates aren't.

**Two kinds of `unsafe` code make promises these rules rely on:**

- **Code that views a shallow value's bytes with `ptr(to:)`** promises never to return or store that view where a sealed type holds it.
- **Code that keeps a value through a raw pointer**, reading it after the call that gave it the value returns, promises that the holding type says what it holds, since rules 3 and 4 read only types. The type must be scoped if the value is, as a field `*T` makes it for a `T`. It must be unsealed if the value is, or may be, a closure, a function value, a reference to a sized type or an existential reference, as a type parameter, an associated type or a `some P` may be.

**Code that keeps a value through a raw pointer also promises what it hands out of that storage.** What it later hands out borrows nothing that the handing-out call's dependencies don't give it, by the dependency rules and its `where` items. That covers a result, the place a place property hands out, and a store through a `mutable &T` parameter. So storage that one value absorbs into and another hands out of, such as a channel's two ends, holds only unscoped values ([07](../07-concurrency/synchronization.md#queues-and-channels)).

### Mutable views

**Mutable views need an exclusive input.** Otherwise a function could turn a shared borrow into a mutable reference, which would write what another shared borrow still reads. A **mutable view** is a value through which what it views can be changed:

- a mutable reference, such as a `mutable &[T]` or a `mutable &any P`;
- a lock guard;
- an exclusive `SoA` row;
- a `mutating` or `consuming` function value, or a closure with an exclusive capture;
- a value holding one of these.

**An exclusive view is a mutable view that changes only what it views, never itself:**

- a mutable reference ([01](../01-values-and-ownership/references.md#references));
- a lock guard ([07](../07-concurrency/synchronization.md#locks-mutex-and-rwlock));
- an exclusive `SoA` row, whose fields' places lie in the columns ([04](../04-types/data-layout.md#struct-of-arrays-soat));
- a `mutating` function value, whose call changes only the closure it views ([05](../05-protocols-generics-and-closures/functions-and-closures.md#function-typed-values)).

**The other mutable views aren't exclusive views, since each may change itself:**

- a `consuming` function value, which ends when it is called;
- a closure literal with an exclusive capture, whose call changes the closure itself;
- a value that holds a mutable view, such as a struct of mutable references, which may change its own fields.

**A scoped value that only holds shared views is no mutable view**, as `List<&Text>` isn't. Neither is a function value made from a named function, or from a literal that captures nothing, since it views no storage.

**A function that returns a mutable view must take a `mutable` argument, or own a mutable view.** A `&` parameter that holds a mutable reference doesn't qualify, since a second view could then write what the first still reads. An `unsafe` function is exempt (next).

```rayo
struct Halves<T>(var low: mutable &[T], var high: mutable &[T]): Scoped

func rest<T>(_ s: mutable &[T]) -> mutable &[T]            // fine: 's' is lent for change
func take<T>(_ h: Halves<T>) -> mutable &[T]               // fine: 'h' is a mutable view the function owns
func peek<T>(_ h: &Halves<T>) -> mutable &[T]              // error: 'h' is only borrowed
```

**`unsafe` code that builds a mutable view answers for it**, since the signature's shape isn't enough: the code can take a dummy `mutable` argument. This covers a mutable reference made from a raw pointer, and a type of the code's own, declared `~Copyable`, that changes what it views through a raw pointer. The code promises that everything the view can change lies in a `mutable` argument's place, or in storage that place owns, or is reached through an exclusive dependency that a `mutable` or owned argument carries. It promises too that none of it is reached only through a `&` argument or what one carries.

**In an `unsafe` function, that promise is its caller's**: that nothing else reaches what the view can change while it lives ([10](../10-errors-and-safety/unsafe-code.md#raw-accesses)). `S.trailing(at:count:)` is one such function ([08](../08-c-interop/imports-and-declarations.md#what-imports-as-what)).

**Two kinds of mutable view may come from a shared input, since their exclusivity is enforced at run time:**

- **A value that depends on an exclusive dynamic access its call begins** (rule 6), as the reference a `Slice`'s `lock()` returns does ([06](../06-memory-and-allocators/owning-values.md#long-lived-views-into-long-lived-buffers)).
- **A value of a guard type** ([Lock guards are released on the thread that took them](dependency-lifetimes.md#lock-guards-are-released-on-the-thread-that-took-them)), whose exclusivity its `Synchronized` type enforces. A `Synchronized` method may return one from a shared `self`, as `Mutex.lock()` does, and any function may pass one on.

```rayo
func lockRegistry(_ s: &Services) -> MutexGuard<Registry> { s.registry.lock() }   // a guard from a shared 's'
```

### Temporaries

**An argument that isn't a place is a temporary**, like `makeArray()` in `first(makeArray())`. A parameter that owns a temporary takes it over, so only its set flows.

**A temporary that is lent, `self` included, lives to the end of its full statement**, and a value depending on it can't outlive that:

```rayo
let x = first(makeArray())      // an error if 'x' is used later
```

A **full statement** is a statement, except that each of these is a full statement of its own:

- a condition of an `if`, `guard`, `while` or `repeat … while`;
- a `when` subject;
- the condition of each arm of a `when` without a subject;
- a `where` guard of a `when` arm or a `catch`;
- the expression that a block ends in, which gives the block's value.

So the temporaries of a condition, a subject or a guard die before the body runs, unless a `when` subject is kept in a hidden local ([01](../01-values-and-ownership/bindings.md#for-and-when-names)). That makes this an error too:

```rayo
if let x = first(makeArray()) { print("\(x)") }    // error: the array dies before the body runs
```

**The temporaries of the expression that a block ends in die with the block, before its locals**, as a local declared last in the block would. Such a temporary may depend on one of those locals, so it can't outlive them:

```rayo
let level = if isRunning {
    let settings = Mutex(Settings())
    settings.lock().value.level          // the lock guard is destroyed first, then the mutex
} else {
    0
}
```

The block's value outlives them both, so it can't lie in one of the block's temporaries, just as it can't lie in one of its locals. A part of a temporary leaves the block as a value ([01](../01-values-and-ownership/references.md#unmarked-places)). So it is an error to end a block in a part that can't be moved out of the temporary, such as an array's element, unless the part's type is implicitly copyable.

**A block's value belongs to the statement around the block, even where nothing takes it.** So a value that `_ =` drops is destroyed as its statement ends, once the block's temporaries and locals are gone:

```rayo
_ = unsafe {
    let config = openConfig()
    openLog(config.fd)               // 'config' is destroyed first, then the log
}
```

**A part of a value that only some branches make leaves the block as each branch allows.** Where the code around the block only reads the part, a branch that makes the value moves the part out of its temporary, and the rest of the temporary dies with the block. A branch that lends the value leaves the part where it lies:

```rayo
let hp = (if inFight {
    (if isBossFight { boss } else { makeEnemy() }).stats     // reads the boss's stats in place, or takes the new enemy's
} else {
    player.stats
}).hp
```

A reference to a place in such a temporary is an error too, except one that a branch gives a `ref let` or a `ref var` ([01](../01-values-and-ownership/bindings.md#if-and-when-as-values)).

**An `unsafe` block that holds one expression and no statements ends no temporaries.** It is that expression, as `unsafe` before the expression is, so its temporaries live to the end of the full statement around it.

**A scoped temporary gets no exemption**, since it may hold data inline that a borrowed callee lends out. Only its set flows in three cases:

- when it is shallow, and the result or absorbing argument is sealed ([above](#shallow-values));
- when the place is reached through a shared reference the temporary holds, which rule 1 drops ([above](#rule-1-projection));
- when the callee's `where` clause says the result, or the place it hands out, `outlives` the parameter it is passed for ([Precise dependencies (opt-in)](dependency-lifetimes.md#precise-dependencies-opt-in)), as a `get` or a place property declared `where return outlives self` does.

So these leave only `table` and `symbols` borrowed:

```rayo
let row = &table.rows()[0]                        // 'rows()' returns a '&[Row]': 'row' depends on what it carries
let syms = symbols.find(Key(text: "if", hash: h))    // a shallow key, and a sealed result
```

**An unscoped shallow temporary contributes nothing.**

**Three kinds of temporary can be kept in hidden locals instead:**

- one that a branch gives a `ref let` or a `ref var` a reference to is kept for as long as the binding ([01](../01-values-and-ownership/bindings.md#if-and-when-as-values));
- a `for` loop's sequence expression keeps its temporaries in hidden locals until the loop ends;
- a closure literal can be kept in a hidden local of a local's scope ([05](../05-protocols-generics-and-closures/functions-and-closures.md#function-typed-values)).
