# Calling Rayo from C

[08 · C interop](../08-c-interop.md)

A C or C++ program uses a library written in Rayo:

```rayo
@export(c) func nav_load(_ desc: NavDesc) -> WeakShared<NavMesh> { ... }   // Shared.leak: the C caller owns the mesh
@export(c, name: "nav_path") func findPath(_ mesh: WeakShared<NavMesh>, _ out: mutable &[Int32]) -> Int32 { ... }

@export(c) @c struct NavDesc(
    var width: Int32,
    var height: Int32,
    var dataPath: *CChar,
)
```

**`@export(c)` functions get C linkage and no mangling, and their parameters and results must have a C representation** ([below](#c-representations)).

- **The name is a promise.** An exported name shares one namespace with every C symbol the program links or loads. So `@export` on a function is an unverified promise ([10](../10-errors-and-safety/unsafe-code.md#unverified-promises)): nothing else in the program defines that name, and every C caller of it calls this signature. The build fails when two objects it links define one name.
- **The name doesn't start with `_Y`.** Every other Rayo function compiles to a symbol that starts with `_Y`, so an exported name that starts with it is a compile error, as an `extern(c) func`'s is ([Declaring C functions](imports-and-declarations.md#declaring-c-functions)).
- **Parameters pass in their types' C representations.** A parameter that owns its argument passes the value. A reference parameter passes what its type's representation gives: a pointer, or a pointer and a count. The same holds for `@c func`, the form a callback takes ([below](#callbacks)).
- **Errors are values.** A function that can fail returns a `Result`, which crosses as the table below gives ([below](#c-representations)), so its failure type needs a C representation too. An error union has none, since the order of its members is left open ([11](../11-compilation-model.md#what-the-language-leaves-open)).
- **Panics stay in Rayo.** A panic in the body is reported as any panic is ([10](../10-errors-and-safety/panics.md#panics)), and Rayo never unwinds.
- **Not generic.** An `@export` function has no type parameters and no `some P` parameter, since C calls one symbol.

**The build writes a C header for each module.** It holds these, each in its C representation ([below](#c-representations)):

- every exported function;
- every `@export(c)` type;
- every type that the signature of one of the module's exported functions, `@c func`s or `extern(c) func`s uses;
- every type that one of the module's `@c` types uses.

**Every generated header declares `rayo_int_t` and `rayo_uint_t`**, typedefs of `intptr_t` and `uintptr_t`, which `Int` and `UInt` cross as, since the import table lists those first among the C types of each ([below](#c-representations)). C's `#ifndef` can't test for a typedef, so the header guards each with a macro it defines alongside it, as `_SIZE_T_DEFINED` guards `size_t`. So several generated headers can be included together. A header that Rayo imports back gives them as `Int` and `UInt` again, as it gives any typedef of `intptr_t` and `uintptr_t` ([What imports as what](imports-and-declarations.md#what-imports-as-what)).

**For each `List`, `String` and `TrailingArray` type among them, the header declares a free function**: an `@export` function whose parameter owns the value, which it destroys. So a call of the free function enters Rayo as any call from C does ([below](#c-entries-and-threads)).

## C representations

**A type's C representation is the C type its values cross to C as.** It has the Rayo type's size and alignment, and these rules give it:

- **Imported types.** Each Rayo type that a C type imports as ([What imports as what](imports-and-declarations.md#what-imports-as-what)), such as `Int32`, `Bool`, a raw pointer, `Simd<Float, 4>` or an imported `@c union`, crosses as that C type. When several import as it, it crosses as the first one the import table lists that the target has, so `*T?` crosses as `T*`.
- **C aliases.** A type written with one of the C aliases, such as `CChar` or `CLong`, crosses as the C type it stands for, so `*CChar` is a `char*` in a generated header.
- **The table below.** The types in it cross as it gives, provided every type they are built from, such as a struct's fields or a `List<T>`'s `T`, has a C representation too. The `T` of a `Handle` or of a weak pointer to a concrete type needn't have one, since only the bits cross.
- **No size 0.** Since a C representation has its type's size and C has no type of size 0, a struct with no stored fields or a `[0 of T]` has none.

| Rayo | C representation |
| --- | --- |
| `&T`, `mutable &T` of a sized `T` | `const T*`, `T*`, never null |
| `&[T]` | `struct { const T* ptr; rayo_uint_t count; }` |
| `&Text` | `struct { const char* ptr; rayo_uint_t count; }` |
| `mutable &[T]` | `struct { T* ptr; rayo_uint_t count; }` |
| `Void` or `Never` as a result | `void`, and `_Noreturn` for `Never` |
| `static &[T]`, `static &Text` | as `&[T]` and `&Text`: data that lives as long as the program, which C may keep |
| struct | the C struct that declares its fields in layout order ([04](../04-types/structs.md#structs)), packed as the struct is, each in its representation |
| `[N of T]` field | a `T name[N]` field, each element in its representation |
| tuple | a C struct whose member `_i` is element `i`, declared in layout order ([04](../04-types/collections.md#tuples-ranges-and-arrays)), each in its representation |
| `Simd<T, N>` over a number type, other than the vector types the table above imports | `struct { _Alignas(A) T lanes[N]; }`, where `A` is the vector's alignment, the smaller of its size and 64, so a 3-lane vector's fourth slot is padding ([04](../04-types/numbers-and-math.md#vector-layout)) |
| union | the C union its layout gives ([04](../04-types/enums.md#untagged-unions)), each member in its representation |
| enum without payloads | its stored integer type, the raw type if it has one ([04](../04-types/enums.md#enums)), with a constant per case holding its stored value |
| enum with payloads | `struct { tag; union { … } }`, its tag as an enum without payloads stores it |
| `T!E` whose `T` has size 0 and whose `E` isn't `Never`, such as `Void!IoError` | `struct { tag; E failure; }`, since C has no type of size 0 for the success |
| `T!E` whose `E` has size 0 and isn't `Never`, such as `Int32!Timeout` for an empty `struct Timeout: Error` | `struct { tag; T success; }`, for the same reason; with both of size 0, `struct { tag; }` |
| `T!Never` | `T`'s representation, since it is laid out as `T` ([10](../10-errors-and-safety/typed-errors.md#what-a-failure-type-names)) |
| `T?` with a niche | same layout as `T`, with one value meaning `nil` (below) |
| other `T?` | `struct { T value; bool has; }` |
| `Handle<T>`, `WeakPointer<T>`, `WeakShared<T>` | `uint64_t`: the bits (`h.bits`, `w.bits`), which only Rayo resolves |
| `List<T>`, `String` | `struct { T* ptr; rayo_uint_t count; rayo_uint_t cap; uint64_t alloc; }` (below) |
| `RawAllocation` | `struct { void* address; rayo_int_t size; rayo_int_t align; uint64_t alloc; }` ([10](../10-errors-and-safety/unsafe-code.md#raw-allocations)) |
| `TrailingArray<H, E>` | `struct { H* ptr; rayo_uint_t count; uint64_t alloc; }`, where `ptr` points at the header and the `count` elements start at the offset 04 gives ([04](../04-types/data-layout.md#a-header-and-trailing-elements-trailingarray)), which the generated header names |

- **The `nil` value of a niche** is the one 04 gives ([04](../04-types/enums.md#optionals)), and the generated header names it.
- **A `String` that still uses a `static &Text`'s bytes** ([04](../04-types/collections.md#strings)) has `cap` 0 and a non-null `ptr`.
- **The builtins in the table are laid out as their C structs**, interior padding included. So on a 32-bit target, a `&[T]` has 4 bytes of padding after its `ptr`, and it isn't padding-free there, nor is a type that holds one ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)).

**Every other type has no C representation**, and can't appear in an exported signature or a `@c` type. That includes:

- function-typed values other than `@c` pointers;
- weak pointers and weak links to `any P`;
- std's `Name`, whose value means something only to this program's interner ([04](../04-types/collections.md#collections-and-strings));
- any type whose layout the language or a library leaves open ([11](../11-compilation-model.md#what-the-language-leaves-open)), such as a task's state, `&any P`, `mutable &any P`, `Slice`, `Pin` and `LocalPin`;
- any type that is or holds a `Synchronized` value, which synchronizes itself and whose identity is its address ([07](../07-concurrency/synchronization.md#atomics-and-locks)).

## What a C entry hands back to C

**A reference handed back to C refers to what it depends on** ([02](../02-views-and-dependencies.md#dependencies)), and C uses it only while that memory lives. What a C entry ([below](#c-entries-and-threads)) hands back to C is its scoped result, and whatever it stores through a `mutable &T` parameter or through a reference a parameter carries.

**Once a C entry returns, nothing in Rayo holds what it borrowed**: a lock guard is released, and an open no longer counts as a use of its allocator ([06](../06-memory-and-allocators/arena-safety.md#opening-an-owning-value-checks-it)).

**So what a C entry hands back to C may depend only on these:**

- its parameters;
- `const`s;
- places in a global `let`'s own storage, reached through stored fields, inline array elements and enum payloads only, since no global is destroyed ([07](../07-concurrency/global-state.md#shutdown)).

**What it hands back never depends on a lock guard, `Once.get()` or an owning value's storage**, such as a global `List`'s elements. A reset or an unregistration could free those while C still holds what was handed back.

## Ownership that crosses to C

**Ownership crosses to C in these ways:**

- as a `List`, `String` or `TrailingArray` that a C entry returns to C or stores through a `mutable &T` parameter C lent, or that Rayo passes to an owning parameter of an `extern(c) func` or a `@c` pointer ([above](#c-representations));
- as a weak pointer from `UniquePointer.leak`, which comes back through `adopt` ([03](../03-handles-and-objects.md#weak-pointers-as-bits-and-handing-objects-to-c));
- as a weak link from `Shared.leak`, which comes back through `adopt` ([06](../06-memory-and-allocators/owning-values.md#sharedt-data-with-many-owners));
- as a `RawAllocation` through `Box.leak` and the `unsafe` `Box.adopt` ([06](../06-memory-and-allocators/owning-values.md#owning-boxes)).

**An object or a `Shared` value reached through a protocol crosses as its weak pointer's or weak link's bits.** Rayo rebuilds the existential with `WeakPointer<any P>(bits:)` or `WeakShared<any P>(bits:)`.

# Callbacks

A `@c func` is a Rayo function that C can call through a function pointer:

```rayo
let audioEvents = alloc MpscQueue<AudioEvent>(capacity: 256)  // global let: Synchronized, safe from any thread

@c func onAudioEvent(_ user: *Void?, _ event: CInt) {         // runs on the audio library's thread
    audioEvents.push(AudioEvent(raw: event))
}

unsafe { platform_set_audio_callback(onAudioEvent, nil) }
// the program drains audioEvents with pop() wherever it processes input
```

**A function pointer type imported from a C header takes only imported types**, which are plain C data. So C calling through it gives up nothing it passes: each parameter owns a copy of the bits, and C keeps its own. A `@c func` converts to it only when its parameters have the same types ([05](../05-protocols-generics-and-closures/functions-and-closures.md#c-function-pointers)), so one that takes a `List` or a reference doesn't, except by C representations inside `unsafe`.

## C entries and threads

**C may call a C entry from any thread.** A **C entry** is a `@c func`, an `@export` function or a closure literal converted to a `@c` pointer, all of which have the C calling convention.

**A call from C attaches the calling thread on first entry**, if Rayo didn't create it and C hasn't attached it ([Embedding Rayo in a C program](c-contract-and-embedding.md#embedding-rayo-in-a-c-program)). Attaching initializes the thread's thread-locals and gives the runtime its stack's bounds ([What the runtime needs from the platform](c-contract-and-embedding.md#what-the-runtime-needs-from-the-platform)), which Rayo code needs before it runs there.
