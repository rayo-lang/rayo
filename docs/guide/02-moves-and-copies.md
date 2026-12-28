# 2 · Moves and copies

In the first chapter, an enemy lost health when it took a hit. To keep a record of those hits, put their damage in a list. A list allocates memory on the heap for its values, and may allocate more as you add them:

```rayo
var hits = alloc List<Int>()
hits.append(12)
hits.append(30)
log("\(hits.count) hits")       // 2 hits
```

`alloc List<Int>()` makes an empty list of `Int`s. The `alloc` marks it as a value that owns heap memory: Rayo makes you write it wherever such a value is made ([06](../spec/06-memory-and-allocators/allocator-basics.md#allocating-with-alloc)), and chapter 6 shows where the memory comes from ([Memory and allocators](06-memory-and-allocators.md)). `append` adds a value at the end, and `count` says how many values the list holds ([04](../spec/04-types/collections.md#collections-and-strings)). `hits` is a `var`, since appending changes the list.

That heap memory has to be freed when the list is no longer needed, and freed only once. If it's freed too early, something else may get that memory while the list still reads it. Freeing it twice corrupts memory, and never freeing it leaks it.

Rayo frees it for you, with no garbage collector: the compiler places the code that frees it.

## Owners

A list in a function's local variable is destroyed when the function returns:

```rayo
func recordFight() {
    var hits = alloc List<Int>()
    hits.append(12)
    log("\(hits.count) hits")
}                               // 'hits' goes out of scope, and its list is destroyed
```

Every value in Rayo has an **owner**, and lives as long as its owner holds it ([01](../spec/01-values-and-ownership.md)). Here the list's owner is `hits`.

A variable goes out of scope at the end of the block that declares it. Then the value it owns is **destroyed**: everything the value holds is released. For a list, that means its heap memory is freed.

You never write a `free`. The compiler knows where each variable goes out of scope, and puts the code that destroys its value there ([01](../spec/01-values-and-ownership/moves-copies-destruction.md#destruction)).

A value is also destroyed when its owner is assigned another value, since nothing owns the old one any more:

```rayo
var hits = alloc List<Int>()
hits.append(12)
hits = alloc List<Int>()        // the first list is destroyed here
```

## Moves

A parameter declared with a plain type, such as `List<Int>`, takes over the value passed to it ([01](../spec/01-values-and-ownership/parameters.md#parameters)):

```rayo
func archive(list: List<Int>) {
    log("archived \(list.count) hits")
}

var hits = alloc List<Int>()
hits.append(12)
archive(list: consume hits)
log("\(hits.count)")            // error: 'hits' was moved
```

Passing `consume hits` to `archive` **moves** the list. `archive`'s parameter becomes its owner, and `hits` holds nothing any more. So using `hits` after the call is an error: there's no list in it to use ([01](../spec/01-values-and-ownership/moves-copies-destruction.md#moves)).

The call says `consume`, so a reader sees the move where it happens, without a trip to `archive`'s declaration. Leaving it out is an error that tells you what to write:

```rayo
archive(list: hits)             // error: 'archive' takes 'List<Int>'; write 'consume hits'
```

Moves are how Rayo frees the list's memory exactly once. A move hands the list from one owner to the next, so the list never has two owners at once. Here `archive`'s parameter ends up with it. The function reads its count, then destroys the list when it returns. `hits` holds nothing when it goes out of scope, so it has nothing to destroy.

A move is also cheap. The list itself is only a few bytes, which say where its heap memory is and how big it is. A move hands those bytes to the new owner, and the values on the heap stay where they are.

A `var` that has been moved from can be assigned a new value, and is usable again:

```rayo
hits = alloc List<Int>()
hits.append(5)                  // fine
```

A function that only needs to read the list doesn't have to take it over. A parameter written `&List<Int>` **borrows** its argument: it reads the value without owning it, and the call passes `hits` with no mark, which lends it ([Borrowing](03-borrowing.md)). Passing a list that way moves nothing, so the caller still owns the list afterwards. Operators such as `-` only read their values too, and so does `\(…)` inside quotes, so neither needs a mark.

## Adding to a list

A list owns the values in it, so `append`'s parameter takes over what it's given. Adding a variable's number to a list still leaves the variable usable, with nothing written:

```rayo
let best = 30
hits.append(best)
log("best is \(best)")          // fine: best is 30
```

The list owns a copy of the 30, and `best` keeps its own. An `Int` is **implicitly copyable**: its type promises that a copy is cheap, so wherever a variable of it is handed on, Rayo copies it, with nothing written ([01](../spec/01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)). The number types and `Bool` are implicitly copyable, and so are a few small values the standard library declares that way, such as `Vec3`.

A struct you declare isn't, unless it says so. Chapter 1's `Enemy` holds only numbers, but handing a variable of it to `append` needs a word that says what happens to the variable:

```rayo
var wave = alloc List<Enemy>()
let boss = Enemy(pos: .zero, hp: 500)
wave.append(boss)               // error: write 'consume boss' or 'copy boss'
wave.append(consume boss)
log("boss has \(boss.hp)")      // error: 'boss' was moved
```

With `consume`, the list owns the enemy, just as a list of strings would own a string added the same way. `boss` is a `let`, and it still moved. A `let` can't change, but it can hand its value over. After that, it can't be used at all. So wherever you can use a `let`, it still holds the value it started with.

In C++ or Swift, `boss` would be copied quietly, since an `Enemy` is a few plain numbers. Rayo makes you choose between a move and a copy instead, and a move is no slower: it copies at most the same few bytes a copy would ([01](../spec/01-values-and-ownership/moves-copies-destruction.md#moves)). So a second enemy never appears unless you ask for one.

A value written in the call, as in `hits.append(12)`, is made right there, so no variable gives anything up.

## Copies

To add `boss` to the list and still use it afterwards, add a copy:

```rayo
let boss = Enemy(pos: .zero, hp: 500)
wave.append(copy boss)
log("boss has \(boss.hp)")      // fine: boss has 500
```

`copy` duplicates a value's own bytes. An `Enemy`'s bytes are the whole value, so the copy is a second, separate enemy ([01](../spec/01-values-and-ownership/moves-copies-destruction.md#copies)). An implicit copy of an `Int` is the same `copy`, made without the word.

A copy's cost grows with the value. An `Int` is one machine word, but a struct can hold a long array, and a quiet copy of it would hide real work in a line that reads like a move. So a struct copies with nothing written only when its author promises its copies stay cheap, by listing `ImplicitlyCopyable`:

```rayo
struct EntityId(let index: UInt32, let generation: UInt32): ImplicitlyCopyable
```

The compiler checks the promise as far as it can: every field must be implicitly copyable too. Everything else that can be copied takes `copy`, so each copy the code doesn't spell out is one its type has declared cheap.

`copy` doesn't work on a list:

```rayo
let backup = copy hits          // error: 'List<Int>' is not copyable
let twin = alloc hits.clone()   // a second list, sharing nothing with the first
```

`copy` would duplicate only the list's own bytes, and those don't hold its values. They only say where the values are on the heap. So a copy of them would be a second list sharing the first one's heap memory. When both lists were destroyed, that memory would be freed twice.

So `copy` works only on a **copyable** type, such as a number or an `Enemy`. A type can be copyable only if it owns nothing outside its own bytes ([01](../spec/01-values-and-ownership/moves-copies-destruction.md#copyable-types)). `List` owns heap memory, so it's **move-only**, and `copy` refuses it.

To get a second list, you have to build one: allocate memory for it, and fill it with values of its own. Only the type knows what it owns and how to rebuild it, so its author writes a method for that, `clone()`. `List` has one. A move-only type you define has one only if you write it. A clone allocates, so you write `alloc` before it, as you do when you make a list.

A clone is meant to be fully independent of the original: changing or destroying one never affects the other. Rayo never calls `clone()` on its own, since it runs the type's code and usually allocates.

## Declaring, assigning and returning

A `let` or a `var` owns the value it holds, as `hits` owns its list. So a variable declared from another one has to say how it gets that value, as a call that takes the value over does, and leaving that out is an error:

```rayo
var hits = alloc List<Int>()
hits.append(12)
let same = hits                 // error: write 'consume' or '&' before 'hits'
```

The error names two ways out, since a list can't be copied (above). `consume` moves the value over, as the rest of this section shows. `&hits` makes a **reference** to the list: a value that refers to the list where it lies, and owns nothing of it, the same way a `&List<Int>` parameter borrows its argument ([01](../spec/01-values-and-ownership/references.md#references)):

```rayo
let same = &hits
log("\(same.count)")            // 1
```

`same` holds a reference to the list in `hits`. Nothing moved and nothing was copied. `hits` still owns the list, and `same` only borrows it. The `&` says so where `same` is declared, so a reader knows at once that `same` has no list of its own.

A borrow comes with one restriction. `same` can't change the list, and the list can't change while you still use `same` either:

```rayo
let same = &hits
hits.append(5)                  // error: 'hits' is borrowed by 'same' (used below)
log("\(same.count)")
```

Once `same` isn't used any more, `hits` can change the list again. Chapter 3 shows the rest of borrowing, including `mutable`, which borrows a value to change it ([Borrowing](03-borrowing.md)).

To move the list into the new variable instead, write `consume` before it, as the call to `archive` did ([01](../spec/01-values-and-ownership/moving-values-out.md#moving-values-out)):

```rayo
let finished = consume hits
log("\(hits.count)")            // error: 'hits' was moved
```

Assigning to a variable that already exists works the same way, with `consume`, or `copy` for a copyable value:

```rayo
alloc func newRound() -> List<Int> {
    var round = alloc List<Int>()
    round.append(0)
    return consume round
}

let current = alloc newRound()  // 'current' owns the new list
var older = alloc List<Int>()
older = current                 // error: write 'consume' before 'current'
older = consume current         // older's first list is destroyed, and 'current' holds nothing
```

`return` hands a value to the caller, so it says what it does with a variable, as a call does: `return consume round` moves the list out, and leaves `round` holding nothing as the function ends. `newRound` builds the list it hands back, so it is declared `alloc func`, and a call to it takes `alloc`, as making a list does. Chapter 6 shows what that gives the function ([Memory and allocators](06-memory-and-allocators.md#the-ambient-allocator)).

An implicitly copyable value needs no word at all. Declaring or assigning a variable from one copies it:

```rayo
var hp = 100
let before = hp                 // a copy: 'hp' and 'before' each hold 100
hp -= 10
log("lost \(before - hp)")      // lost 10
```

`before` keeps the old value past the change, since it holds a copy of its own. Declared as `let before = &hp` instead, `before` would hold a reference that borrows `hp`. Then `-=` would be an error, since `hp` can't change while `before` is still used. And `consume hp` still moves the number, leaving `hp` empty, if that is what you mean.

## A value that may have moved

The compiler follows every path through the code to know whether a variable still holds a value. Here the list moves on only one path:

```rayo
var hits = alloc List<Int>()
if bossFight {
    archive(list: consume hits)
}
log("\(hits.count)")            // error: 'hits' may have been moved
```

When `bossFight` is true, `archive` takes the list. By the time it returns, it has destroyed the list or handed it to another owner. Either way, `hits` holds nothing, and `hits.count` would read a list that isn't there. The compiler can't know whether `bossFight` will be true, since that's decided only when the program runs. So it rejects the read.

The fix is to make sure every path leaves `hits` holding a list ([01](../spec/01-values-and-ownership/moving-values-out.md#places-that-hold-no-value)):

```rayo
if bossFight {
    archive(list: consume hits)
    hits = alloc List<Int>()
}
log("\(hits.count)")            // fine
```

If `hits` isn't used again, there's nothing to fix. The compiler still places the code that destroys the list at the end of the block. Which path ran is known only when the program runs, so that code checks then whether there's a list left to destroy.

## Your own clean-up

A list frees its memory when it's destroyed. A type of your own can also have work to do then. Say a fight should end with a line in the log, whichever way the code leaves it. A `struct` declares that work as its **`deinit`**, in a body after its fields:

```rayo
struct Fight(let number: Int, var hits: List<Int>) {
    deinit {
        log("fight \(number): \(hits.count) hits")
    }
}

func fightBoss() {
    var fight = Fight(number: 1, hits: alloc List<Int>())
    fight.hits.append(12)
    fight.hits.append(30)
    log("the boss is down")
}                               // logs "fight 1: 2 hits"
```

Nothing calls the `deinit` by name. It runs whenever a `Fight` is destroyed, so it follows the rules you've already seen: at the end of the block that owns the fight, or when its variable is assigned another one. If the fight moves, its `deinit` runs where its last owner lets it go, and only there. After the `deinit`, the fields are destroyed as well, so the list still frees its own memory.

That is why a type with a `deinit` can't be copied: each copy would run it, and the log would show one fight twice. So a `Fight` always moves:

```rayo
let first = Fight(number: 2, hits: alloc List<Int>())
let again = copy first          // error: can't copy a Fight, since it declares a 'deinit'
```

An `enum` can declare a `deinit` too, after its cases. It runs whichever case the value holds, and what the case holds is destroyed after it.

To end a value before its block does, write `consume` and its name as a statement:

```rayo
let fight = Fight(number: 3, hits: alloc List<Int>())
consume fight                   // logs "fight 3: 0 hits"
log("back to town")
```

## In the spec

- [01 Moves](../spec/01-values-and-ownership/moves-copies-destruction.md#moves): what a move does.
- [01 Moving values out](../spec/01-values-and-ownership/moving-values-out.md#moving-values-out): every construct that moves a value, and what can be moved from.
- [01 Parameters](../spec/01-values-and-ownership/parameters.md#parameters): what a parameter's type says it does with its argument.
- [01 Places given to a position](../spec/01-values-and-ownership/references.md#places-given-to-a-position): where a variable handed on writes `consume`, `copy` or `&`, and where it needs nothing.
- [01 Copies](../spec/01-values-and-ownership/moves-copies-destruction.md#copies): `copy` and `clone()`, which types are copyable, and which copy with nothing written.
- [01 Bindings](../spec/01-values-and-ownership/bindings.md#bindings): what `let`, `var`, `ref let` and `ref var` each do with what they're given.
- [01 Destruction](../spec/01-values-and-ownership/moves-copies-destruction.md#destruction): when a value is destroyed, and in what order.
- [04 Structs](../spec/04-types/structs.md#initializers): where a `deinit` is declared.
- [01 Places that hold no value](../spec/01-values-and-ownership/moving-values-out.md#places-that-hold-no-value): how the compiler tracks what each variable holds on every path.
- [04 Collections and strings](../spec/04-types/collections.md#collections-and-strings): `List` and the other collections.
