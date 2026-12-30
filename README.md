# Rayo

Rayo is a general-purpose systems programming language. It gives the same control over memory, layout and performance as C++, and it adds memory safety: safe Rayo code can't read freed memory or race on data. It does this without a garbage collector, implicit reference counting or lifetime annotations.

Game development is one of Rayo's priorities: engines and gameplay code, of the kind written in C++ today and shipped on consoles.

> [!NOTE]
> **Rayo is in development, and the language is still changing.** The [spec](docs/spec/README.md) describes the whole language, and the compiler builds it a version at a time. The [roadmap](ROADMAP.md) says which features come next. The work happens in the open, for anyone to read and try, and the project [isn't taking contributions yet](#questions-and-problems).

## A first look

This is the language as the spec defines it. The compiler can't build all of it yet.

```rayo
struct Enemy(var pos: Vec3, var hp: Float)
func show(_ e: &Enemy) { print("hp \(e.hp)") }
func heal(_ e: mutable &Enemy) { e.hp = 100 }

var a = Enemy(pos: .zero, hp: 100)
var b = copy a                     // a copy, written out: Enemy is copyable, so this is a memcpy
b.hp = 50                          // changes only 'b'
show(a)                            // a shared borrow: show reads 'a' where it is
heal(mutable a)                    // a mutable borrow: heal changes 'a' in place

var names = alloc List<String>()   // an empty list, which owns the buffer it allocates as it grows
names.append(alloc "grunt")        // a String owns its text, so it is made with 'alloc' too
var moved = consume names          // a move: using 'names' after this is a compile error

var enemies = alloc Pool<Enemy>()
let h = enemies.insert(consume b)  // 'b' moves in; h is a Handle<Enemy>, a small link to it that copies like an Int
enemies.remove(h)
enemies[h]?.hp -= 10               // skipped: the element is gone, so enemies[h] is nil
```

## Try it

This program runs today:

```rayo
func main() {
    var boss = Enemy(hp: 100)
    boss.takeHit(30)
    print(boss.hp)                 // 70
}

struct Enemy(var hp: Int) {
    mutating func takeHit(_ damage: Int) { hp -= damage }
}
```

Rayo has no binaries to download yet, so you build it from a clone of this repository, on macOS 27 or later, Linux or Windows. You need Swift 6.4 and Python 3.9 or later:

```sh
python3 scripts/install_toolchain.py
export PATH="$HOME/.rayo/bin:$PATH"
rayo run program.rayo
```

[TOOLCHAIN.md](TOOLCHAIN.md#build-it) has the steps for Windows, and says what the script installs. Each version comes with a program that shows what it added, such as v0.9's [`pouch.rayo`](examples/v0.9/pouch.rayo), and the [release notes](docs/releases/) say the rest.

## Key ideas

- **Every value has one owner.** Handing a value over moves it, and the code shows what it does with each place: `consume a` moves it, `mutable a` lends it for change, and `&a` lends it to be read. Only small types, such as a number or a `Handle`, copy with nothing written ([01](docs/spec/01-values-and-ownership.md)).
- **Borrows stay inside a function.** While a value changes through one borrow, nothing else can touch it, and while it is read, nothing can change it. The compiler checks this in each function on its own, so no signature needs a lifetime ([01](docs/spec/01-values-and-ownership/exclusivity.md#the-law-of-exclusivity)).
- **Longer links are checked at each use.** An enemy's target is a `Handle<T>` or a `WeakPointer<T>`. When what it links to is gone, it reads `nil`, and never dangles ([03](docs/spec/03-handles-and-objects.md)).
- **No data races.** The same borrow rules check the work that code hands to other threads ([07](docs/spec/07-concurrency.md)).
- **Allocation is visible.** Every construction that allocates says `alloc`, and goes through an allocator that the code can name ([06](docs/spec/06-memory-and-allocators.md)).
- **Safety checks stay on.** No build setting turns off the checks that keep memory safe. Code that the compiler can't check is marked `unsafe` ([10](docs/spec/10-errors-and-safety.md)).
- **C works both ways.** Rayo calls C and exports C directly, so every SDK with a C API is reachable ([08](docs/spec/08-c-interop.md)).

## Why Rayo

- **From C++,** Rayo keeps the control over memory and layout. Safe code has no use-after-free, no data races and no undefined behavior, and modules replace headers.
- **From Rust,** Rayo keeps memory safety without lifetime annotations. Stored links, such as a node's parent, are handles and weak pointers, so safe code can express any object graph, cycles included.
- **From Swift,** Rayo keeps the syntax without ARC. It has no implicit reference counting and no copy-on-write, and generics are always specialized.
- **From C#,** Rayo keeps safety without a garbage collector. Memory is released at points you can see in the source, and nothing needs a JIT.

[Why Rayo](docs/why-rayo.md) makes the full case, with the principles behind the design and a small game that uses most of its ideas.

## Read more

| To | Read |
| --- | --- |
| Learn the language | The [guide](docs/guide/introduction.md), eight chapters that start from a first program |
| Look up a rule | The [spec](docs/spec/README.md), a chapter for each topic, and the [glossary](GLOSSARY.md) |
| See how the design is checked | The [validation documents](docs/validation/README.md), with the safety argument and the hard cases |
| Read larger programs | [A gameplay module](examples/gameplay/gameplay.rayo), [a platform module](examples/platform/bindings.rayo) and [a job-parallel simulation](examples/jobs/jobs.rayo), which use the whole language |
| See what works, and what comes next | The [release notes](docs/releases/) and the [roadmap](ROADMAP.md) |
| Find your way around the compiler | [TOOLCHAIN.md](TOOLCHAIN.md#layout), which says what each module holds |

## Questions and problems

Questions and reports are welcome in [GitHub issues](https://github.com/rayo-lang/rayo/issues). A rule that is hard to follow, two parts of the spec that disagree, and a program that the compiler gets wrong are each worth an issue.

Rayo isn't ready for outside contributions yet. The language and its compiler still change too quickly for that, so please open an issue in place of a pull request. This page will say when that changes.

## License

Rayo is released under the [MIT License](LICENSE).
