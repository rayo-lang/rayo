# 11 · Compilation model

Modules decide which declarations a source file can name and what a build checks together. This chapter also states which operations may allocate or dispatch at run time, and what a target must provide to run Rayo.

## Modules and names

```rayo
// in the module 'gameplay'
import engine.math                                        // its public declarations are visible here
public func armor(_ e: &Enemy) -> Float { e.hp * 0.5 }   // visible to every module that imports 'gameplay'
```

**A module is a set of source files checked and built together.** It is what an import names, what `public` exports from, and what the compiler checks against the interfaces of the modules it imports ([below](#type-checking-is-local)).

**A declaration is visible throughout its module, and `public` also exports it** to every module that imports this one. `private` says explicitly that a declaration isn't `public`. A public declaration's signature names only public types.

### Import names

```rayo
import engine.math as m      // named 'm', so 'm.dot' is engine.math's 'dot'
import engine.physics        // named 'physics', the path's last identifier
import(c) "platform.h"       // named 'platform', the header's file name without its extension
```

**An import gives the module it imports a name in the file**, which qualifies that module's declarations, as `m.dot` does:

- **With `as`**, the name is the one `as` gives.
- **Without `as`**, the name is the path's last identifier, or, for `import(c)`, the header's file name without its extension ([08](08-c-interop/imports-and-declarations.md#importing-headers)). A header whose file name isn't an identifier needs `as`.

**When names clash, these rules say which declaration a name means:**

- **A name that the file's own module declares** shadows the imported declarations of that name.
- **A name that two imports declare** must be qualified where it is used.
- **Two imports that give their modules one name** are a compile error, since qualifying by that name couldn't tell the two modules apart.

### No import cycles

**A module that imports itself, directly or through others, is a compile error.** So a program's modules have an import order, which these rules rely on:

- **Generation follows it.** A module's generation reads the lists of the modules it imports, which are final by then ([09](09-compile-time/declaration-generation.md#generation-runs-in-dependency-order)).
- **Startup follows it too.** Startup initializes a module's globals only after those of every module it imports. The build's list orders the modules that the imports leave unordered ([07](07-concurrency/global-state.md#initialization-at-startup)).
- **The initialization check depends on it.** A chain of calls that startup's static check follows from an initializer ends in the initializer's own module, at its own global or one declared after it ([07](07-concurrency/global-state.md#initialization-at-startup)).
- **Error conversions depend on it.** A conversion from one error type to another is declared in one of the two types' modules. Only one of the two can see both types, so no two modules give one pair different conversions ([10](10-errors-and-safety/typed-errors.md#propagating-errors-with-try)).

### The prelude

**Every module sees std's prelude without an import.** The **prelude** is the set of std declarations that every module sees this way.

**For startup order and the initialization checks, the prelude's modules, and every module they import, count as imports of every module outside that set.** So startup initializes that set first, though no import names it ([07](07-concurrency/global-state.md#initialization-at-startup)).

```rayo
struct Optional<T>(var value: T)      // this module's own Optional shadows the prelude's
let lockedOn: Handle<Enemy>? = nil    // 'T?' still means the prelude's Optional
let boxed = Optional(value: 3)        // a name written in the source means this module's Optional
```

**A module's own declaration, or an imported one, shadows a prelude name**, as a declaration named `target` shadows the prelude's `target` ([09](09-compile-time/constants-and-conditions.md#static-if-and-conditional-compilation)). The syntax and rules the language gives meaning to, such as `T?`, `nil`, a literal or a `for` loop, still mean the prelude's declarations, whatever shadows their names in a module. A name written in the source, such as `Copyable` in a conformance list, means what it names there.

**A function shadows only the prelude's function with its labels, conventions and parameter types, and overloads the prelude's other functions of its name.** A call could tell no two such functions apart, so the module's own takes its calls, and every other overload stays one a call can pick:

```rayo
func print(_ x: Int) { … }    // this module's print of an Int
print(1)                      // calls this module's print
print(true)                   // calls the prelude's print of a Bool
```

**The prelude's own code sees the prelude's declarations alone.** So a module's declaration of a name the prelude uses, such as a `write` of its own, changes nothing the prelude's functions do.

**The prelude must hold what the compiler itself relies on, since the language's syntax and rules mean its declarations:**

- the language's own types, such as the numbers, `Never`, `Simd`, `Array` and `UniquePointer`;
- the std types the language names, such as `Allocator` and `Allocating` for `alloc`, and `Text` for string literals;
- the literal protocols ([04](04-types/collections.md#literals));
- the C type aliases ([08](08-c-interop.md));
- the protocols the compiler derives or checks;
- the functions it gives meaning to, such as `precondition`, `typeInfo` and `fma`.

## Type checking is local

```rayo
let dt: Float = 0.016
let step = dt * 2        // '2' is a Float, taken from the other operand in one step
let count = 60           // nothing gives this literal a type, so it is an Int
```

**Type checking needs no search.** Each module is checked against the interfaces of the modules it imports alone, never their bodies. The exception is the generic code that 05 lists as checked at each instantiation, such as a `static if` branch, which needs the bodies it instantiates or runs ([05](05-protocols-generics-and-closures/protocols-and-generics.md#checking-generic-code)).

**A module's interface is its public declarations, and what its public types' fields decide**, such as:

- whether a type is copyable, implicitly copyable, `Sendable`, `Frozen`, `Pod`, shallow or sealed;
- its niche;
- its layout.

**The interface carries those facts because other modules' checks need them, and the fields that decide them may be private.** Whether `copy` applies to an imported value, for one, depends on whether its type is copyable, which depends on all of the type's fields ([01](01-values-and-ownership/moves-copies-destruction.md#copyable-types)). Whether a binding of an imported value's place copies it with nothing written depends on whether the type is implicitly copyable, which the compiler confirms from the same fields ([01](01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)).

**These rules keep type checking local:**

- **Inference.** An expression's type comes from its operands and the expected type, and no later use changes it.
- **Literals.** A literal gets its type in one local step: from the expected type, the other operand, or a generic parameter the other arguments bind ([05](05-protocols-generics-and-closures/operators.md#operators)), else its default, such as `Int` or `Double` ([04](04-types/collections.md#literals)).
- **Operators.** Operator candidates come only from the two operand types ([05](05-protocols-generics-and-closures/operators.md#operators)).
- **Implicit conversions.** They are a fixed set, each decided by the expected type alone: widening along a fixed order, and the few non-numeric ones that 05 lists ([05](05-protocols-generics-and-closures/implicit-conversions.md#implicit-conversions)). The only conversions code declares are an error type's `@converts` initializers, which apply under `try` and `throw` ([10](10-errors-and-safety/typed-errors.md#propagating-errors-with-try)).
- **Declared signatures.** A public function's return type is written, or `Void` when omitted, never inferred, and conformances are declared.
- **Generics.** They are checked once, at definition, except what 05 lists as checked per instantiation ([05](05-protocols-generics-and-closures/protocols-and-generics.md#checking-generic-code)).
- **Overloads.** Overloads on argument labels are free. Type-only overloads are allowed, and resolved per call without backtracking ([05](05-protocols-generics-and-closures/functions-and-closures.md#functions-and-closures)).

## Runtime costs

```rayo
for e in &enemies {                 // a plain loop over memory, in every build
    total += e.hp
}
let step = vec.normalized * speed   // vector arithmetic: no hidden call where the processor has the operations
```

**No build of a program does work at run time that its source doesn't show, beyond the calls the language makes for it**, such as a `deinit` at a scope's end ([05](05-protocols-generics-and-closures/functions-and-closures.md#functions-and-closures)). Those calls include the software routines that compute an integer or floating-point operation where the target's processor has no instruction or sequence of instructions that serves ([04](04-types/numbers-and-math.md#integer-overflow-division-and-shifts), [04](04-types/numbers-and-math.md#floating-point)). That means:

- no reference counting;
- no copy-on-write uniqueness checks;
- no implicit boxing beyond a `Closure`'s context ([05](05-protocols-generics-and-closures/functions-and-closures.md#unscoped-closures-closuref));
- no call through a witness table outside `any P`, since generics are monomorphized ([05](05-protocols-generics-and-closures/protocols-and-generics.md#instantiation)).

**A program's run-time checks are the ones that 10 lists** ([10](10-errors-and-safety/checks-and-build-modes.md#the-checks)). They are of two kinds:

- **Checks the operations themselves make**, such as bounds and stack space.
- **Checks a type or declaration announces.** These include:
    - the exclusivity of object pointers ([03](03-handles-and-objects.md)) and of thread-locals ([07](07-concurrency/global-state.md#thread-locals));
    - an owning value's allocator word, checked at each open, which counts as a use of its allocator while what it lends lives ([06](06-memory-and-allocators/arena-safety.md#opening-an-owning-value-checks-it));
    - a global's initialization where the compiler can't prove it ([07](07-concurrency/global-state.md#initialization-at-startup)).

**The runtime's own work happens in these places:**

- at startup, which draws the process seed before any global's initializer runs ([07](07-concurrency/global-state.md#initialization-at-startup));
- at each entry from C, the first of which on a thread attaches that thread ([08](08-c-interop/calling-rayo-from-c.md#c-entries-and-threads));
- at a thread's teardown ([07](07-concurrency/global-state.md#thread-teardown));
- at shutdown ([07](07-concurrency/global-state.md#shutdown));
- in the operations that call it, such as a reset.

### Functions that are never calls: `@inline`

```rayo
@inline func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

speed = lerp(speed, topSpeed, 0.1)  // the body runs in place, in every build
```

**`@inline` lets a library function run without a call, as a builtin operation does.** `std.math`'s `Vec3` declares its operations `@inline`, so calling one never becomes a call at run time. Its body's own operations run as they would anywhere, so one the processor lacks may still call a software routine, as 04 allows a `Simd` operation to ([04](04-types/numbers-and-math.md#simd-and-math)).

**A direct call to an `@inline` function is never a call at run time, in any build: its body runs in place.** The same holds for an `@inline` initializer, and for the accessors of an `@inline` computed property or subscript, which are functions too. The one exception is the call that would close a cycle that an instantiation makes (below).

- **Only direct calls run in place.** A call through `any P`, a closure, a function value or a `@c` pointer is an ordinary call. So is a call from C to an `@inline` function that is `@export`. A function value made from an `@inline` function is an ordinary function.
- **A requirement call in generic code is direct.** Generics are monomorphized ([05](05-protocols-generics-and-closures/protocols-and-generics.md#instantiation)), so each instantiation calls its type argument's witness, and an `@inline` witness runs in place.
- **No cycles.** An `@inline` function that reaches itself through direct calls to `@inline` functions is a compile error, since its body would run in place inside its own expansion, without end. An `@inline` cycle that only an instantiation makes, through a requirement call, isn't an error. In that instantiation, the call that would run an `@inline` function in place inside its own expansion is an ordinary call.
- **Its body is part of what it exports.** A module that calls it needs its body to build, since the body runs in place in the caller, though not to type-check.

## Compile errors and warnings

**A program that breaks one of the language's rules has a compile error, and the compiler rejects it.** A module that imports itself is one ([above](#no-import-cycles)). A program with a compile error doesn't build, so it never runs.

**A warning flags code that is likely a mistake but has a defined meaning.** The compiler reports a warning as it reports a compile error, and still builds the program. **A program with warnings compiles and runs as if they weren't there**, since each warning is about code whose meaning the spec already defines.

**Which checks are warnings is stated where each check is specified**, as each compile error is. Both are found as the program compiles, unlike a diagnostic check, which runs as the program runs and stops it when it fails ([10](10-errors-and-safety/checks-and-build-modes.md#check-levels)).

## What the spec defines

**The spec defines the language, the run-time behavior that programs can rely on, and the contracts that libraries implement.** The run-time behavior includes what panics, and the order of startup, thread teardown and exit. How a toolchain or runtime implements these, and everything built on the language, is outside the spec.

**Contracts** are what a library implements for the language to call or to trust:

- the protocols the language calls or derives, such as `Sequence`, the literal protocols, `Equatable`, `Awaitable` and `Attribute`;
- every `unsafe protocol`, such as `Synchronized` and `AllocatorImpl`, whose conformances the compiler can't check ([10](10-errors-and-safety/unsafe-code.md#unverified-promises));
- the wake contract of `Poll` and `Waker`: an awaitable returns `.pending` only once it has arranged a wake of the `Waker` it was given ([07](07-concurrency/tasks.md#waking-a-task));
- the promise of code that lends a scoped value to another thread ([07](07-concurrency/thread-work.md#the-librarys-promise)).

**std types appear where a rule or an example uses one**, such as `List` and `String` for literals, and the locks and queues for concurrency. The spec then states what that type checks ([10](10-errors-and-safety/checks-and-build-modes.md#the-checks)). The rest of std's catalog, and runtime policy ([below](#what-the-language-leaves-open)), are left to libraries and implementations.

## What a target must provide

**A target is the processor and platform a program is built for, and the language asks of it only what this section and 08 state.** The language assumes no particular compiler or way of generating code. Its main requirements are a pointer width of 16, 32 or 64 bits, a C ABI that matches Rayo's types, atomics that are lock-free at the sizes `Atomic<T>` accepts, and a processor that orders loads through a loaded address. Its platform also supplies the few services the runtime needs ([08](08-c-interop/c-contract-and-embedding.md#what-the-runtime-needs-from-the-platform)). The implementation, in turn, keeps the rules below on every target. So small and sandboxed targets qualify, such as an AVR or Cortex-M microcontroller, or WebAssembly without shared memory ([below](#webassembly)).

**Nothing the language defines generates code while a program runs.** Generics are instantiated ([05](05-protocols-generics-and-closures/protocols-and-generics.md#instantiation)), and compile-time code runs ([09](09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const)), when the program builds. So every program can be compiled ahead of time, and runs on platforms that forbid generating code at run time, such as iOS and many consoles.

**A target's pointer width is 16, 32 or 64 bits.** The **pointer width** is the size of the target's pointers, Rayo's raw pointers included ([10](10-errors-and-safety/unsafe-code.md#raw-pointers)), and code reads it as `target.pointerBitWidth` ([09](09-compile-time/constants-and-conditions.md#static-if-and-conditional-compilation)). `Int` and `UInt` have the pointer width, so their range, and the point where their arithmetic overflows, follow the target ([04](04-types/numbers-and-math.md#numbers)). A type larger than `Int.max` bytes, such as `[1 << 31 of UInt8]` on a 32-bit target, is a compile error there, since no pointer difference could span it.

**A target's C ABI, which every call into C and every export follows, matches Rayo's own types where the two meet ([08](08-c-interop/calling-rayo-from-c.md#c-representations)).** It:

- represents integers in two's complement, and `float` as IEEE 754 binary32, as Rayo's integers and its `Float` are, and `double` as binary64 or binary32, which import as `Double` and `Float` ([04](04-types/numbers-and-math.md#numbers));
- has an 8-bit `char`, the exact-width integer types, and a one-byte `bool` holding 0 or 1, which import as Rayo's sized integers and `Bool` ([08](08-c-interop/imports-and-declarations.md#what-imports-as-what));
- has data and function pointers of its pointer width, whose null is all zero bits;
- has `size_t`, `ptrdiff_t`, `intptr_t` and `uintptr_t` of its pointer width too, which import as `CSize`, `CPtrDiff`, `CIntPtr` and `CUIntPtr` ([08](08-c-interop/imports-and-declarations.md#what-imports-as-what));
- places a struct's members, in the order it declares them, by the rules of 04 ([04](04-types/structs.md#structs)), so a Rayo struct crosses to C as the C struct that declares its fields in layout order ([08](08-c-interop/calling-rayo-from-c.md#c-representations)). It packs a record as `@layout(.packed)` and `@layout(.packed(N))` do ([04](04-types/structs.md#layout-attributes)). It aligns each integer, floating-point value, `bool` and pointer to a power of two no larger than its size, which is that type's alignment in Rayo too.

**A target's atomic operations and fences have the guarantees of the C++20 memory model that Rayo uses, and are lock-free at every size `Atomic<T>` accepts**, since none of Rayo's atomic operations blocks ([07](07-concurrency/synchronization.md#atomics-and-locks)). Those sizes are 1, 2 and 4 bytes on every target, and 8 bytes on a target with lock-free 64-bit atomics, which every target with 64-bit pointers must have. An atomic is aligned to its size on every target ([07](07-concurrency/synchronization.md#atomics-and-locks)).

**An atomic operation is lock-free when it never waits for another thread.** On a target with several cores, that takes the processor's own atomic instructions. On a single-core target, an operation that masks interrupts around its plain loads and stores is lock-free too, since no other thread can run until it ends. So a single-core processor without atomic read-modify-write instructions is a target, such as ARMv6-M, the Cortex-M0 and M0+, or a RISC-V core without the A extension.

**On a single-core target whose processor has no atomic instruction for an operation, the implementation may build the operation by masking interrupts**, inline or as a call into its runtime. Masking brings two conditions:

- **Single-core is the declared target's property.** Building for such a target and running on a chip with more cores breaks it, since masking interrupts doesn't stop the other cores.
- **Masking needs privileged execution.** Code that runs unprivileged, as under a memory protection unit, reaches those atomics through a privileged call. A target that offers no such call can't use masking, so it isn't such a target.

**A target's processor orders a load before a later load through the address that load read, cumulatively.** Say the first load read its address from a store `S`. A write `W` counts for `S` when any of these holds:

- **Released.** `W` happens before a release fence that comes before `S` on `S`'s thread, or `S` is a release store that `W` happens before.
- **Synchronized.** `W` happens before a release that `S`'s thread synchronized with before `S`. An acquire read by that thread synchronizes with it, or a read followed by an acquire fence, both before `S`.
- **Carried.** `W` counts for a store `R` that `S`'s thread read before `S`, and that thread ordered the read before `S`: `S`'s value or address depends on it, or the read is an acquire.

Then the second load reads a value no older, in its location's modification order, than any write that counts for `S`.

**"Synchronized" covers the writes that happen before a release, not the release store itself, once a thread synchronizes with it.** A lock's acquisition of any design does, since it reads a release sequence headed by the unlock, perhaps at a later read-modify-write. Program order alone isn't enough: a write followed on its own thread by an acquire read isn't ordered before that thread's later store. The "Carried" condition covers the rest: a write that only counts for `R`, without happening before the read, such as one released on a third thread and passed along by dependent stores.

**Common processors give this ordering, 32-bit ones included.** ARMv8 and RISC-V give it through other-multi-copy atomicity, and Power and ARMv7 through the cumulativity of their barriers under the standard C++ mapping, as do stronger processors. A single-core processor, as many microcontrollers are, gives it since all its threads see one memory.

**The implementation keeps every dependency that this ordering acts on**, since the processor orders only the dependencies the code it runs still has. Every function the implementation supplies, whether compiled from Rayo or part of its runtime or software routines:

- never breaks an address dependency between a load and a later load through the pointer it loaded, such as by replacing that pointer with a value it guessed;
- keeps a store whose value or address comes from a load after that load, and never stores a value it guessed.

So an address passed on through any chain of threads, by `.relaxed` atomics included, still brings what was released before it was first stored, since passing a value on stores what was read. The rules by which creating a `Shared` value, registering an allocator or interning a `Name` happens before its uses rest on this ([07](07-concurrency/synchronization.md#atomics-and-locks)).

**Every function the implementation supplies guards the stack as a Rayo frame does**, its runtime's and its software routines' included. It probes the stack as it grows it, or, where the platform has no guard pages, checks on entry that the stack it needs is left ([10](10-errors-and-safety/panics.md#running-out-of-stack)). So none of them writes past a stack's end.

**A target needs no floating-point hardware**, since a floating-point operation its processor lacks is computed in software, with the same result ([04](04-types/numbers-and-math.md#floating-point)).

### WebAssembly

**WebAssembly without shared memory is a target, and counts as single-core**, since its one thread sees its memory alone. WebAssembly with shared memory isn't covered: its memory model gives no ordering through an address dependency, and a browser's main thread can't park ([08](08-c-interop/c-contract-and-embedding.md#what-the-runtime-needs-from-the-platform)).

**On WebAssembly, the engine keeps a call stack of its own**, beside the stack in linear memory that compiled code keeps its frames' data on. Linear memory has no guard pages, so Rayo frames check the stack in it on entry ([10](10-errors-and-safety/panics.md#running-out-of-stack)), and nothing checks the engine's stack. Running out of either stack ends the program, but exhausting the engine's stack traps, so the program ends without the report and the other steps that end it otherwise ([10](10-errors-and-safety/panics.md#what-ends-the-program)).

## What the language leaves open

**Two implementations, or two builds of one program with the same build declarations ([09](09-compile-time/attributes-and-runtime-data.md#what-a-build-declares)), can disagree about a safe program only in the points below.** Evaluation order is fixed ([01](01-values-and-ownership/parameters.md#evaluation-order-and-when-a-calls-borrows-begin)), and so are every integer result and every float result that IEEE 754 defines exactly ([04](04-types.md)). Safe code has no undefined behavior.

**What is left is timing and order, some representations, what libraries and builds choose, and limits:**

- **Thread timing**, and the early polls that a task's deadline may cost it ([07](07-concurrency/tasks.md#waking-a-task)).
- **The process seed**, which startup draws anew for each run ([04](04-types/collections.md#hash-maps-and-sets)). So what a `Hasher` whose seed derives from it outputs can differ even between two runs of one build, and so can any order that depends on that output, such as that of a `Map` with the default `SeededHashing`.
- **Destruction order**: the order in which a reset or an unregistration runs the `deinit`s of the objects it destroys ([03](03-handles-and-objects.md#objects-in-arenas-and-other-allocators)), and in which a thread's teardown destroys its objects ([07](07-concurrency/global-state.md#thread-teardown)).
- **The bits of a NaN result**, which only reading its bytes as another type observes: a bit cast, a union read, a run cast or an atomic compare-and-swap.
- **Where values and code live**: the address in a raw pointer, and an address's alignment beyond what its type guarantees. `reinterpret` observes that alignment when it checks a run of storage whose type guarantees less than the target type needs ([04](04-types/data-layout.md#plain-data-pod-and-bit-casts)). Compile-time code observes neither, since only queries whose answer freezing keeps run there ([10](10-errors-and-safety/unsafe-code.md#raw-pointers)). Safe code never sees where a function's code lives.
- **The bits of weak pointers and weak links**, which `w.bits` shows ([03](03-handles-and-objects.md#weak-pointers-as-bits-and-handing-objects-to-c), [06](06-memory-and-allocators/owning-values.md#sharedt-data-with-many-owners)).
- **The values of the ids and hashes that the language defines only by what they identify**: `T.id` and `T.layoutId`. Each implementation keeps them the same from build to build ([09](09-compile-time/reflection.md#what-reflection-can-read)). The order of an error union's members, which follows its members' `T.id`s, is left open with them ([10](10-errors-and-safety/typed-errors.md#error-unions)).
- **Whether two types' `T.id`s collide.** A collision fails the build ([09](09-compile-time/reflection.md#what-reflection-can-read)).
- **The layouts below**, which only `T.size`, `T.alignment`, `T.isPaddingFree` and `T.layoutId` observe, and whose values no `Closure` stores inline ([05](05-protocols-generics-and-closures/functions-and-closures.md#unscoped-closures-closuref)):
    - a task's state and an interpolated literal's value, which the compiler builds ([07](07-concurrency/tasks.md#semantics), [04](04-types/collections.md#strings));
    - the builtin `SoA<T>` ([04](04-types/data-layout.md#struct-of-arrays-soat));
    - `Slice<T>` ([06](06-memory-and-allocators/owning-values.md#long-lived-views-into-long-lived-buffers));
    - the existential references `&any P` and `mutable &any P`, beyond their pointer and witness table ([01](01-values-and-ownership/references.md#layout)), and function-typed values ([05](05-protocols-generics-and-closures.md));
    - the runtime's `BlockHeader` ([06](06-memory-and-allocators/allocator-implementations.md#writing-an-allocator-allocatorimpl)).
- **A `Closure`'s layout**: its size, and how much of its captures it holds inline, so whether converting a closure to one allocates ([05](05-protocols-generics-and-closures/functions-and-closures.md#unscoped-closures-closuref)).
- **What a library leaves open**, such as:
    - the last bits of a math function like `sin`;
    - `Hasher`'s algorithm, and so what a `Hasher` outputs from a given seed, such as `FixedHashing`'s, and any order that depends on it, though one build gives the same output at compile time and in every run ([04](04-types/collections.md#hash-maps-and-sets));
    - the layout of its types, such as std's `Pin<T>`, `LocalPin<T>` or `FieldInfo`;
    - the bits of handles ([03](03-handles-and-objects.md#pools-and-handles)).
- **What a build reports**: the call sites it passes to allocators, or 0 ([06](06-memory-and-allocators/allocator-implementations.md#writing-an-allocator-allocatorimpl)), and what a panic report contains ([10](10-errors-and-safety/panics.md#what-a-panic-does)).
- **Resource limits**, and so where an allocation, a registration, an object's creation, a thread start, a deep recursion or a count fails ([10](10-errors-and-safety/panics.md#what-panics), [07](07-concurrency/thread-work.md#starting-a-thread-runtimestartthread)):
    - how much memory an allocator can supply ([06](06-memory-and-allocators/allocation-lifecycle.md#allocation-failure));
    - how many allocators may be registered, at once and over the run, and how many times one may be reset ([06](06-memory-and-allocators/allocator-implementations.md#how-values-record-their-allocator));
    - how many objects may be created over the run ([03](03-handles-and-objects.md#destroying-an-object));
    - how many threads the platform can start ([07](07-concurrency/thread-work.md#starting-a-thread-runtimestartthread));
    - how much stack a thread has;
    - how far each count kept for safety goes ([10](10-errors-and-safety/panics.md#what-panics)).
- **Whether a `const` evaluation, or a chain of generic instantiations, finishes within the toolchain's limits** ([09](09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const), [05](05-protocols-generics-and-closures/protocols-and-generics.md#instantiation)). That decides only whether the program builds. Whether a global `let`'s compile-time run finishes within those limits decides only whether the global is initialized at startup or placed in read-only data ([07](07-concurrency/global-state.md#initialization-at-startup)).
