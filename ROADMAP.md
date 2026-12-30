# Roadmap

Rayo's [spec](docs/spec/README.md) defines the whole language, and `rayoc` builds it a small version at a time. Each version adds features of the spec end to end: a program that uses them parses, checks, compiles, links and runs. This file gives the feature set of the version being built, once it is planned, and the path to a standard library written in Rayo, a version to a line. The [release notes](docs/releases/) say what each released version added.

## What a version is

**Each version lists its feature set, once.** The list says what the release will hold, so it stays the same as those features come to run, until the release moves it into the version's notes. The work toward the version, what of it is left, and its bugs and refactors are in the [issue tracker](https://github.com/rayo-lang/rayo/issues).

**A version builds one or two features, each a feature of the spec**, such as fixed-width integers or the prelude. Its list names each part of them that it builds, their compile errors included.

**A version is done when every feature it lists runs end to end, and its proof program shows it.** The proof program is one Rayo program, `examples/v0.N/<name>.rayo`, with its expected output beside it in `<name>.out`. A driver test runs it, in debug and in release builds, on macOS arm64, Linux x64, Windows x64 and Windows arm64. A feature's tests check it in detail, each at the lowest level that can see what it checks, as [TOOLCHAIN.md](TOOLCHAIN.md#where-a-test-goes) says, so the proof program only puts the features to work together. The other programs in `examples/` use the whole language, more than `rayoc` compiles, and no test runs them.

**A version that builds part of a spec feature leaves the rest mapped in [Not yet planned](#not-yet-planned)**, so every feature of the spec is in a release, in a version here or in that list.

**A finished version is tagged**, as `v0.10.0`, and the tag marks it done. Its section leaves this file for its release notes, `docs/releases/v0.N.md`. A version ships no binaries, and is built from source as [TOOLCHAIN.md](TOOLCHAIN.md) says.

## v0.10: properties, subscripts, secondary initializers and extensions

A type declares the rest of its members. A secondary initializer makes a value from other arguments than its fields ([04](docs/spec/04-types/structs.md#initializers)), and an extension declares members of a type outside its body ([05](docs/spec/05-protocols-generics-and-closures/functions-and-closures.md#static-and-instance-members)). A computed property or subscript gives part of a value a name of the type's choosing, whether that part is stored or worked out ([02](docs/spec/02-views-and-dependencies/place-and-value-properties.md)).

v0.10 adds:

- `init` in the body of a struct, which calls `self.init`, and a call that chooses among a type's initializers, the primary one included, by the overload rules ([04](docs/spec/04-types/structs.md#initializers));
- `self` in an `init` as a whole value that the body may change after `self.init`, and the compile errors for using it before, for a path that calls `self.init` twice, and for one that returns without it;
- the compile errors for initializers that call each other and never reach the primary one, for two that take the same arguments, for `self.init` outside an initializer, and for returning a value inside one;
- `init` in the body of an enum, which builds its value by assigning `self` a whole one, under the same rule ([04](docs/spec/04-types/enums.md#enums));
- `extension` of a struct or an enum of the program or the prelude, and of a type of the language such as `Int`, which adds methods, static functions, initializers, computed properties and subscripts;
- `init` in an extension of a type of the language, which builds its value by assigning `self` a whole one, as an enum's does;
- the compile errors for a stored field, a case or a `deinit` in an extension, and for a member that the type already has;
- value properties, with a `get` that returns a value and maybe a `set` that takes a new one, where any other change works on a copy that `set` writes back ([02](docs/spec/02-views-and-dependencies/place-and-value-properties.md#value-properties-get-and-set));
- place properties, with a `borrow` that lends a place in `self` for reading and maybe a `mutate` that lends it for change, with no copy, and in `unsafe` code a place that a raw pointer in `self` leads to ([02](docs/spec/02-views-and-dependencies/place-and-value-properties.md#place-properties-borrow-and-mutate));
- `mutating` on a property or a subscript, whose `get` or `borrow` may then change `self`, with the compile errors for one that changes `self` without it, and for reading a `mutating` one on a place that can't change;
- the compile errors for a `set` without a `get`, a `mutate` without a `borrow`, accessors of both kinds together, one written twice, a computed `let`, a computed property without a type, and a stored field in a type's body;
- the compile errors for a `borrow` that hands out its place without `&`, and a `mutate` without `mutable`;
- the compile error for a `borrow` or a `mutate` that hands out a place outside `self`, such as a local, in safe code ([02](docs/spec/02-views-and-dependencies/place-and-value-properties.md#the-place-lies-in-its-sources));
- subscripts of both kinds, which share a type by their labels and parameter types, as functions share a name;
- the base and the arguments of a property evaluated once, however it is used;
- a `get` that only reads run where it is evaluated, and the accessors of a place that a call lends run as the call begins, with each `set` once it returns ([01](docs/spec/01-values-and-ownership/parameters.md#evaluation-order-and-when-a-calls-borrows-begin));
- a property's accessor as an access to all of `self` under the law of exclusivity ([01](docs/spec/01-values-and-ownership/exclusivity.md#which-places-overlap));
- static value properties with a `get`, read through the type;
- the compile errors for a change through a property with no `set` or `mutate`, and for moving a value out of a place property;
- the compile error for a computed property that shares its name with a field, a method or another property.

## The path to std in Rayo

The versions after v0.10 lead to a standard library written in Rayo and compiled as a module of its own. It holds `Optional`, `Result`, ranges, `Box`, `List`, `String` and `Text`, the protocols `Copyable`, `Equatable`, `Comparable`, `Hashable` and `Formattable`, the allocators and printing. Each line names what its version is for. A version gets its feature set, in a section of its own above this one, when it is planned, and until then its line may change. A line that names more than the one or two features a version builds is split into several versions then.

- **v0.11: references held as values.** `ref var` bindings, a temporary lent to a `&T`, and the dependencies that check every view.
- **v0.12: protocols, conformances and user-declared operators**, on concrete types, so `==` and `<` work on a struct.
- **v0.13: generics, and optionals.** `T?` is std's `Optional<T>`, the first type of std that the language itself leans on.
- **v0.14: runs, text and the iteration protocol.** `[T]` and `Text` behind a reference, string literals, ranges and tuples as values, and a `for` loop over any type that conforms.
- **v0.15: `const`, globals and the rest of `static if`.** std's constants and its code for each target. `static if`, `static for` and `static error` are renamed to `meta if`, `meta for` and `meta error`, since `static` is also the word for a type's static members and for data that lives as long as the program. The version also adds `meta func` to the spec and to `rayoc`. It declares a function that runs only at compile time. A regular function can't call a meta function, and a meta function can't call a regular one.
- **v0.16: allocators and heap storage.** `alloc`, the raw-memory operations, `Box` and `List`.
- **v0.17: typed errors and strings.** `throw`, `try`, `defer` and `Result`, with the unwinding of a panic, which leaves a scope as a `throw` does, then `String`, `Formattable` and `print` of any value.
- **v0.18: closures and function values**, which `map`, `filter` and `sort(by:)` take.
- **v0.19: modules and access control.** std is compiled as a library of its own, and a program imports what it uses.

Concurrency, handles and objects, reflection and generated declarations, SIMD, `import(c)` and hash maps come after that library.

## Not yet planned

This list maps every feature of the spec that neither a release nor v0.10 builds in full. The list is in no order: [the path above](#the-path-to-std-in-rayo) orders the features it names. Where part of a feature is built, its line names the part that isn't.

Declarations and types:

- an `init` that can fail, as `init(mass: Float) -> Self!PhysicsError` ([04](docs/spec/04-types/structs.md#initializers));
- `.init(…)` of any type but an inline array, and the other implicit members, such as `.zero` ([05](docs/spec/05-protocols-generics-and-closures/operators.md#operators));
- stored static properties, and static place properties ([05](docs/spec/05-protocols-generics-and-closures/functions-and-closures.md#static-and-instance-members), [02](docs/spec/02-views-and-dependencies/place-and-value-properties.md#the-place-lies-in-its-sources));
- optional place properties, place properties that hand out a tuple of places or have a `where` clause, `unsafe` accessors, and generic subscripts ([02](docs/spec/02-views-and-dependencies/place-and-value-properties.md));
- default arguments and field defaults ([01](docs/spec/01-values-and-ownership/parameters.md#default-arguments), [04](docs/spec/04-types/structs.md#initializers));
- a `deinit` or `~Copyable` declared in an extension, and `PlainDeinit` ([04](docs/spec/04-types/structs.md#initializers), [02](docs/spec/02-views-and-dependencies/dependency-lifetimes.md#when-destroying-a-value-counts-as-using-it));
- layout attributes, `@align` and packed structs, and the data layouts `Pod`, `TrailingArray` and `SoA` ([04](docs/spec/04-types/structs.md#layout-attributes), [04](docs/spec/04-types/data-layout.md#plain-and-specialized-data-layouts));
- types and functions declared inside a function ([05](docs/spec/05-protocols-generics-and-closures/functions-and-closures.md#functions-and-closures));
- nested types, and a program's own `typealias` declarations ([04](docs/spec/04-types/structs.md#structs), [12](docs/spec/12-grammar/declarations.md#files-and-declarations));
- extensions of an array or a pointer type, extensions with a conformance or a `where` clause, and protocol extensions ([12](docs/spec/12-grammar/declarations.md#files-and-declarations), [05](docs/spec/05-protocols-generics-and-closures/protocols-and-generics.md#protocol-extensions));
- tuples ([04](docs/spec/04-types/collections.md#tuples-ranges-and-arrays));
- `.init(each:)` and `[_ of T]` ([04](docs/spec/04-types/collections.md#tuples-ranges-and-arrays));
- optionals, `T?`, which the prelude declares as the generic enum `Optional<T>` ([04](docs/spec/04-types/enums.md#optionals));
- an enum's raw type and raw values, with `E(rawValue:)`, which returns an optional ([04](docs/spec/04-types/enums.md#enums));
- an enum with no cases, and `@nonexhaustive` ([04](docs/spec/04-types/enums.md#enums));
- a `when` whose subject isn't an enum, expression patterns, as `0..<10` or `maxHp`, and type patterns, as `e as ParseError` ([04](docs/spec/04-types/enums.md#matching-with-when-and-choosing-with-if));
- a float literal as a pattern, as in `.circle(0.5)` ([04](docs/spec/04-types/enums.md#matching-with-when-and-choosing-with-if));
- untagged unions ([04](docs/spec/04-types/enums.md#untagged-unions));
- `Half`, and the implicit widening of a floating-point type to a wider one and of an integer to a float ([04](docs/spec/04-types/numbers-and-math.md#conversions));
- `Int.min`, `Int.max`, `min` and `max` ([05](docs/spec/05-protocols-generics-and-closures/functions-and-closures.md#static-and-instance-members), [05](docs/spec/05-protocols-generics-and-closures/operators.md#equality-and-ordering));
- the `truncating:` and `clamping:` conversions between integers, and `Int(clamping: f)` and the other clamping conversions of a float ([04](docs/spec/04-types/numbers-and-math.md#conversions));
- named functions for a float's truncated remainder and its IEEE 754 remainder, which stand in for `%`, since floats have none ([04](docs/spec/04-types/numbers-and-math.md#floating-point));
- the wrapping, saturating, bitwise and shift operators ([04](docs/spec/04-types/numbers-and-math.md#integer-overflow-division-and-shifts));
- SIMD vectors ([04](docs/spec/04-types/numbers-and-math.md#simd-and-math));
- text ([04](docs/spec/04-types/collections.md#strings));
- `print` of any `Formattable` but an `Int`, a `UInt` or a `Bool`, such as text, an interpolated literal, an `Int8` or a `Float` ([04](docs/spec/04-types/collections.md#printing)).

Statements and control flow:

- `for` loops over any subject but an inline array or an integer range, by the iteration protocols, and a pattern in place of a loop's name ([04](docs/spec/04-types/collections.md#iteration));
- ranges as values, and the ranges bounded at one end, as `..<n` and `i...` ([04](docs/spec/04-types/collections.md#tuples-ranges-and-arrays));
- labeled `break` and `continue`, and `repeat`-`while` ([04](docs/spec/04-types/collections.md#iteration));
- several conditions in one `if` or `while` ([01](docs/spec/01-values-and-ownership/bindings.md#conditions));
- `guard`, and a `when` with no subject ([04](docs/spec/04-types/enums.md#matching-with-when-and-choosing-with-if));
- `do` blocks ([10](docs/spec/10-errors-and-safety/typed-errors.md#handling-errors-with-do-and-catch));
- `defer` and typed errors ([10](docs/spec/10-errors-and-safety/typed-errors.md#typed-errors)).

Ownership and borrowing:

- `ref var` bindings, as `ref var m = mutable p`, other than a payload's or a loop's name, and the errors for a `ref var` given `&p` and a `ref let` given `mutable p` ([01](docs/spec/01-values-and-ownership/bindings.md#bindings-that-refer-to-a-place));
- `&` of a temporary, as `&makeEnemy()`, and a value lent to a `&T`, as `show(makeEnemy())` ([01](docs/spec/01-values-and-ownership/references.md#making-a-reference));
- `consume` of any place but a local, an owning parameter or a field of one, such as a temporary ([01](docs/spec/01-values-and-ownership/moving-values-out.md#moving-values-out));
- `replace(mutable p, with: v)` and `swap(mutable a, mutable b)`, which are generic, and take a value through a reference for change ([01](docs/spec/01-values-and-ownership/moving-values-out.md#what-can-be-moved-from));
- `ImplicitlyCopyable` listed by a struct or an enum with payloads, and implicit copies of tuples, `Handle` and `T?` ([01](docs/spec/01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types));
- implicit copies in the positions that don't make them yet, such as a condition's binding, a `for` or `when` name and a tuple literal's element ([01](docs/spec/01-values-and-ownership/moves-copies-destruction.md#implicit-copies));
- a field of a temporary as a method's receiver, as `makeWorld().boss.describe()` ([01](docs/spec/01-values-and-ownership/references.md#unmarked-places));
- `copy` of a field of a temporary, as `copy makeEnemy().stats`, and a `let` of one, which owns it ([01](docs/spec/01-values-and-ownership/moves-copies-destruction.md#copies));
- references held as values, as `let best = &enemies[0]` holds a `&Enemy`, and the other views, which are [scoped values](docs/spec/02-views-and-dependencies/scoped-values.md), with the dependencies that check them ([01](docs/spec/01-values-and-ownership/references.md#references), [02](docs/spec/02-views-and-dependencies.md#dependencies));
- a place lent where a `&T` is expected anywhere but in an argument, as `let top: &Enemy = enemies[0]` lends one, and the conversions of the reference it makes, as to a `&[T]` ([05](docs/spec/05-protocols-generics-and-closures/implicit-conversions.md#places-lent-where-a-reference-is-expected));
- closures and function values ([05](docs/spec/05-protocols-generics-and-closures/functions-and-closures.md#closure-kinds));
- handles and objects ([03](docs/spec/03-handles-and-objects.md#03--handles-and-objects)).

Protocols, compile time and modules:

- conformances, protocols and user-declared operators, which bring `==` and the comparisons to arrays, `Hashable` to pointers and enums, and a derived `==` to enums with payloads ([05](docs/spec/05-protocols-generics-and-closures/protocols-and-generics.md#protocols-and-generics), [05](docs/spec/05-protocols-generics-and-closures/operators.md#operators));
- type values, `T.self` and `Type<T>`, anywhere but as `cast(to:)`'s argument ([05](docs/spec/05-protocols-generics-and-closures/protocols-and-generics.md#value-parameters-and-type-values));
- `const` and globals, and the compile error for a `const` index out of range ([09](docs/spec/09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const), [07](docs/spec/07-concurrency/global-state.md#global-state));
- a `static if` on anything but `target.platform`, such as a `const`, a flag or a type, and `static error` ([09](docs/spec/09-compile-time/constants-and-conditions.md#static-if-and-conditional-compilation));
- reflection, generated declarations and the other compile-time features ([09](docs/spec/09-compile-time.md#09--compile-time));
- attributes, among them `@inline` ([09](docs/spec/09-compile-time/attributes-and-runtime-data.md#attributes), [11](docs/spec/11-compilation-model.md#functions-that-are-never-calls-inline));
- access control and modules ([11](docs/spec/11-compilation-model.md#modules-and-names)): until then, a program sees every declaration of std's source, the host's write function included.

Safety, memory and the platform:

- the check for running out of stack, which ends the program with a report before anything is written past the stack's end ([10](docs/spec/10-errors-and-safety/panics.md#what-ends-the-program));
- `precondition`, `assert`, `unreachable` and `Never` ([10](docs/spec/10-errors-and-safety/panics.md#assert-and-precondition), [04](docs/spec/04-types/enums.md#enums));
- unwinding, and catching a panic ([10](docs/spec/10-errors-and-safety/panics.md#what-a-panic-does));
- `unchecked` blocks and `@checks` ([10](docs/spec/10-errors-and-safety/checks-and-build-modes.md#check-levels));
- heap storage: allocators, generics, and owning collections such as `List` ([06](docs/spec/06-memory-and-allocators.md#06--memory-and-allocators), [04](docs/spec/04-types/collections.md#collections-and-strings));
- concurrency ([07](docs/spec/07-concurrency.md#07--concurrency));
- `*T?`, which needs optionals ([10](docs/spec/10-errors-and-safety/unsafe-code.md#raw-pointers));
- `&p[0..<n]` and a run's `baseAddress`, which need ranges and runs ([10](docs/spec/10-errors-and-safety/unsafe-code.md#raw-pointers), [04](docs/spec/04-types/collections.md#runs-of-elements));
- the rest of `unsafe` code: `unsafe func`, `*Void`, the conversions between a pointer and an integer, the alignment queries, the raw-memory operations, such as `p.move()`, raw allocations and hardware access ([10](docs/spec/10-errors-and-safety/unsafe-code.md#raw-memory), [10](docs/spec/10-errors-and-safety/unsafe-code.md#unsafe-code));
- `@safe` modules ([10](docs/spec/10-errors-and-safety/unsafe-code.md#safe-modules));
- `import(c)` of C headers ([08](docs/spec/08-c-interop.md#08--c-interop));
- an `extern(c) func` that takes or returns any type with a C representation but an integer, a `Bool` or a raw pointer, such as a struct or a `Float`, and linking a program's own C code ([08](docs/spec/08-c-interop/imports-and-declarations.md#declaring-c-functions));
- `@c` function pointers ([05](docs/spec/05-protocols-generics-and-closures/functions-and-closures.md#c-function-pointers));
- calling Rayo from C, through exported functions and callbacks ([08](docs/spec/08-c-interop/calling-rayo-from-c.md#calling-rayo-from-c));
- embedding Rayo in a C program ([08](docs/spec/08-c-interop/c-contract-and-embedding.md#embedding-rayo-in-a-c-program)).

Besides the spec's features, the toolchain needs a way to pick one of several installed versions ([#216](https://github.com/rayo-lang/rayo/issues/216)), and `rayoc` a way to compile std as a library of its own, in place of compiling its source with every program.
