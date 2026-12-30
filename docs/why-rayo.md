# Why Rayo

Some programs can't leave memory to someone else. A game engine has a few milliseconds to finish a frame, so it decides where its data lies, when it allocates and when it frees. C++ lets it do all of that, and trusts it to make no mistakes. The mistakes show up later, as a crash far from the line that caused it.

Rayo is for the same programs. It leaves those decisions to you, and refuses the mistakes. This page explains the idea behind it, how it compares with C++, Rust and Swift, and what it asks of you in return.

## Two kinds of link

Most memory bugs come from a link to something that is gone. Rayo starts from the observation that there are two kinds of link, and that they need different checks.

**Most links are short.** A function borrows a value, reads or changes it, and returns. The compiler can see all of that in one function, so it checks it there, and the check costs nothing when the program runs:

```rayo
for h in &hits {
    if h > 100 {
        hits.append(h)    // error: 'hits' is borrowed by the loop
    }
}
```

In C++ this loop compiles, and reads freed memory once the list has to grow.

**Some links have to last.** An enemy remembers the player it chases from one frame to the next, and the player may leave in between. No compiler can know when that happens. So Rayo stores such a link as a handle, and checks it each time the program uses it:

```rayo
struct Enemy(
    var pos: Vec3,
    var hp: Float,
    var target: Handle<Player>?,
)

// Does nothing if the player that 'h' refers to has left.
players[h]?.hp -= 10
```

A handle to something that is gone reads `nil`. It never points at freed memory, or at whatever took its place.

This split is the heart of the language. What the compiler can prove, it proves. What it can't, the program checks as it runs, and the type says so. Safe code is made of those two alone. What neither can check, such as a call into C, is marked `unsafe` ([01](spec/01-values-and-ownership.md#tiers-of-checking)).

## You can see what code costs

The code says when it moves a value, copies one, or makes one that owns memory:

```rayo
// Moves the enemy. 'grunt' can't be used after this.
let boss = consume grunt

// Copies it.
var twin = copy boss

// Lends the copy to a function that changes it.
heal(mutable twin)

// Allocates memory for a list.
var names = alloc List<String>()
```

Only small, cheap types copy with nothing written, such as a number or a handle. Nothing counts references unless you ask for a type that does, and nothing pauses the program to collect garbage. A list still allocates as it grows, and always from the allocator that made it.

An allocation can also say where its memory comes from. `frameArena.alloc List<Mesh>()` takes it from an arena, which frees everything at once when the frame ends. In C++, a pointer that outlives the arena's reset reads whatever is there now. In Rayo, a list that outlives it panics at the line that uses it ([06](spec/06-memory-and-allocators.md)).

## If you come from C++

You keep what you use C++ for: control over layout, allocators of your own, and direct calls to any C API.

What goes away is the undefined behavior. Safe Rayo code can't read freed memory, write past the end of an array, or use a value after it was moved. The checks that make sure of it stay on in release builds.

**Threads are checked too.** Two jobs may run at the same time only if neither writes what the other uses, and the compiler enforces that:

```rayo
var total: Float = 0
enemies.forEachInParallel { e in
    // Fine: each call has an enemy of its own.
    e.hp -= 5

    total += e.hp    // error: many threads would write 'total' at once
}
```

**Results don't depend on the compiler.** Every integer operation has a defined result, and arguments are evaluated from left to right. The compiler never reorders or fuses floating-point arithmetic, so a sum or a product has the same bits on every platform and in every build ([04](spec/04-types/numbers-and-math.md#floating-point)).

**There are no headers.** A module is checked against what other modules make public. Reflection is part of the language, so an editor or a serializer can read a type's fields without a tool that generates code before the build ([09](spec/09-compile-time.md)).

## If you come from Rust

Rust proved that a systems language can be safe without a garbage collector, and Rayo checks short borrows in much the same way. The two part ways on long-lived links.

Rust would like the compiler to prove those as well. That takes lifetimes in signatures and in types, and data whose parts point at each other is hard to express. In Rayo a borrow never lasts longer than the scope that lent it, so there are no lifetimes to write. At most, a signature names what its result or an argument borrows from. A node that needs a link to its parent keeps a handle or a weak pointer, and any graph can be built in safe code, cycles included ([03](spec/03-handles-and-objects.md)).

Unsafe code stays closer to C. Any number of raw pointers may refer to the same memory, whatever types they point to, and the spec lists the [rules they follow](spec/10-errors-and-safety/unsafe-code.md#raw-accesses) in one place.

## If you come from Swift

Rayo reads much like Swift. What it leaves out is the work that Swift does behind your back.

Swift counts references to its objects, and its optimizer decides how much of that counting remains. A harmless change can bring some of it back in the middle of a hot loop. Rayo moves values in place of counting them, so there is nothing for the optimizer to remove. Generic code is always compiled for the types it is used with, which keeps unoptimized builds fast enough to test with.

An object links to others with handles and weak pointers, which don't keep them alive. So two objects that refer to each other don't leak.

## What Rayo asks of you

Every design gives something up. These are Rayo's choices:

- **You write more.** `consume`, `copy`, `mutable` and `alloc` are words that other languages leave out.
- **Some checks run with the program.** Following a handle costs a check, and so does indexing an array. No build setting turns them off, but an `unchecked` block can skip some of them where you have measured that it matters ([10](spec/10-errors-and-safety/checks-and-build-modes.md#unchecked-blocks)).
- **A long-lived link can be stale.** The compiler doesn't promise that a handle's target is still there, so your code says what to do when it isn't.
- **There is no C++ interop.** A library with a C API works directly. One that has only a C++ API needs a thin C wrapper around it.

## A small game

This is most of the above in one place. Enemies chase a player, and many threads move them at once:

```rayo
import std.math
import std.pool
import std.jobs

struct Player(var pos: Vec3)

struct Enemy(
    var pos: Vec3,
    var target: Handle<Player>?,
)

// A pool owns its values, and gives out handles to them.
struct World(
    var players = alloc Pool<Player>(),
    var enemies = alloc Pool<Enemy>(),
)

func chase(_ world: mutable &World, dt: Float) {
    world.enemies.forEachInParallel { e in
        // Skip an enemy with no target, or whose target has left the game.
        guard e.target != nil, ref let player = &world.players[e.target] else {
            return
        }

        // Take a step toward the target.
        e.pos += (player.pos - e.pos).normalized * 4 * dt
    }
}

func main() {
    var world = World()
    let hero = world.players.insert(Player(pos: .zero))
    _ = world.enemies.insert(Enemy(pos: Vec3(10, 0, 0), target: hero))

    // The enemy takes a step toward the hero.
    chase(mutable world, dt: 0.016)

    // The hero is gone, so the enemy stays where it is.
    world.players.remove(hero)
    chase(mutable world, dt: 0.016)
}
```

There is no lock, and nothing to free by hand. The loop runs on many threads because each call changes only its own enemy, and all of them only read the players. If a line in it changed a player, the program wouldn't compile.

The [gameplay example](../examples/gameplay/gameplay.rayo) is a larger program in the same style, and the [guide](guide/introduction.md) teaches the language from the beginning.
