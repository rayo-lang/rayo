# Imports and declarations

[08 · C interop](../08-c-interop.md)

C headers define names and types in C's terms. `import(c)` maps those declarations into a Rayo module, so code can name the functions and data they expose. An imported declaration retains C's calling and memory rules; code must meet those rules when it uses the declaration. A C function that no imported header declares, such as one in the program's own C code, is declared to Rayo with `extern(c) func`.

**The parentheses of `import(c)` and `extern(c)` name the language of the declarations, and `c` is the only language the spec defines.** Any other name there is a compile error.

## Importing headers

```rayo
import(c) "platform.h"                                    // declarations land in module 'platform'
import(c) "SDL3/SDL.h" as sdl                             // explicit name
import(c) "vendor/fmod.h" as fmod where prefix: "FMOD_"   // strips the prefix: FMOD_System_Create → fmod.System_Create
```

**`import(c)` makes a header's declarations available in a Rayo module**, each as the Rayo declaration that the mapping gives it ([below](#what-imports-as-what)). An import may also take a prefix to strip and a config block:

- **`prefix:`** strips a case-sensitive match from the start of each imported function, type, enumerator, macro and variable name. A name keeps its prefix when stripping it would leave text that doesn't start an identifier, as `FMOD_3D` would, or a name that collides with another.
- **Config blocks.** An import may end with a **config block**, `unsafe { … }`, of rules about the header's C. The compiler takes each rule on trust, so the block is spelled `unsafe` ([10](../10-errors-and-safety/unsafe-code.md#unverified-promises)). Each rule is a `struct`, `union` or `enum S in "h"`, which names the header to take the type `S` from ([below](#the-identity-of-an-imported-type)). A rule names its type by its C tag, before `prefix:` is stripped.

**Each `import(c)` reads its header with only the preprocessor definitions the build declares for that import** ([09](../09-compile-time/attributes-and-runtime-data.md#what-a-build-declares)), so no other import's macros reach it. Two imports of one header may therefore read it differently, each with its own definitions.

### The identity of an imported type

**An imported type is one type wherever it is reached from, whatever definitions it is read with.** So `SDL_Window` is one type whether a module imports `SDL3/SDL.h` or `SDL3/SDL_video.h`.

**Its identity is its kind, `struct`, `union` or `enum`, the file that defines it, and its name there:**

- **A tagged type's name** is its tag, before any `prefix:` is stripped.
- **An untagged type's name** is the first typedef that names it, kept distinct from every tag. An untagged type that no typedef names is identified by its position among the untagged types declared directly in the struct or union that holds it, together with that holder's identity. One that nothing holds is identified by its position among its file's untagged types.
- **A tag gives way to a typedef of a different type, a function, a variable or an enumerator that shares its identifier.** The other declaration takes the plain Rayo name, and the tagged type imports as `struct_Shape`, `union_Shape` or `enum_Shape`.

So two untagged types with the same fields are still two types, and a tag can lose its plain name:

```c
typedef struct { float x, y; } Vec2;              // the type named Vec2 in this file
typedef struct { float x, y; } Point;             // a second type, although its fields match
struct Shape { float radius; };                   // imports as struct_Shape: the typedef below takes the name
typedef struct { float w, h; } Shape;             // imports as Shape
struct stat { … };                                // POSIX's <sys/stat.h> defines the struct first
int stat(const char* path, struct stat* buf);     // POSIX: the function is stat, and the struct is struct_stat
```

**A type that a reading only declares is a type of its own**, since two libraries may each keep a private `struct buffer`, and a declaration doesn't say whose it means. It is identified by the first file that declares it in the reading's include order, and imports as `@opaque`:

```c
struct sockaddr;      // declared, not defined in this reading: an @opaque type of its own
```

**An import can name a header whose reading has the type**, with a rule in its config block:

```rayo
import(c) "mylib.h" unsafe { struct sockaddr in "sys/socket.h" }   // take struct sockaddr from sys/socket.h's reading
```

**Naming a header `h` this way asserts, unchecked, that the type is the one of that kind and tag in the reading of `h` with the import's definitions.** The build fails if that reading doesn't declare it. The named reading may only declare it too, as every public header does for a library's handle type that no header defines, such as Wayland's `struct wl_surface`. So imports that name one header for it share one opaque type.

**Two readings of one identity must agree, since they import as one type:** they give it the same kind, layout, fields, cases and attributes, or the build fails. Such a failure comes, for example, when one header defines a macro before including another, or when two imports read the type with definitions that change it. So modules that import `SDL3/SDL.h` with and without `SDL_MAIN_HANDLED` share one `SDL_Window`. An import that names a header for a type its own reading only declares takes that header's reading of the type.

### Calling imported functions

**Every imported C function is `unsafe` to call**, since a header can't say that a pointer outlives a call, or that a buffer holds `n` elements.

**As a value, an imported function converts as any `unsafe func` does**: to `unsafe` function types and `Closure`s of them, and to `@c` function pointer types, whose calls all need `unsafe` ([05](../05-protocols-generics-and-closures/functions-and-closures.md#c-function-pointers)).

**A `@safe` module can `import(c)` a header, to name its types and constants, but it can't call its functions or use its variables**, since both need `unsafe`, which such a module rejects ([10](../10-errors-and-safety/unsafe-code.md#safe-modules)).

### What imports as what

**The table gives the Rayo form of each C type and declaration that Rayo imports.**

| C | Rayo |
| --- | --- |
| `int8_t` … `int64_t`, `uint8_t` … `uint64_t` | `Int8` … `Int64`, `UInt8` … `UInt64` |
| `uintptr_t`, `size_t` | `UInt` (below) |
| `intptr_t`, `ptrdiff_t` | `Int` (below) |
| `float`, `bool` | `Float`, `Bool` |
| `double` | `Double`, or `Float` where the target's C ABI makes it binary32, as on an AVR |
| `void` as a function's result | `Void` |
| `_Float16`, where the target's C ABI has it | `Half` |
| `int`, `long`, `char` and C's other standard integer types | `CInt`, `CLong`, `CChar` and the like (below) |
| `T*` | `*T?` (nullable), or `*T` when annotated `_Nonnull` or inside `NS_ASSUME_NONNULL`-style regions |
| `const T*` | as `T*`, with the `const` dropped: Rayo has no pointer-const |
| `void*` | `*Void?` |
| `T arr[N]`, as a struct field or a variable | `[N of T]`. As a parameter, C adjusts it to `T*`, which imports as above |
| `__m128`, `float32x4_t`, `__m128i`, `int32x4_t` | `Simd<Float, 4>` / `Simd<Int32, 4>` ([04](../04-types/numbers-and-math.md#simd-and-math)), passed by value in vector registers under the platform ABI |
| `struct S { ... }` | `@c struct S` with the same layout, fields and bitfields ([below](#structs-unions-and-enums)) |
| anonymous `union`/`struct` members | Their fields are accessible directly on the enclosing struct, as in C |
| flexible array member `T data[]` | The struct without the member, as a `TrailingArray` header (below) |
| `__attribute__((packed))` / `#pragma pack(n)` / `__attribute__((aligned(n)))` | `@layout(.packed)` / `@layout(.packed(n))` / `@align(n)`, with identical layout ([04](../04-types/structs.md#packed-structs-and-under-aligned-places)) |
| incomplete `struct S;` that the reading doesn't define, and that no header its import names for it defines ([above](#the-identity-of-an-imported-type)) | `@opaque struct S`: only usable as `*S`, and it binds no type parameter, though `*S` does ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#type-parameters-stand-for-sized-types)) |
| a struct or union whose layout Rayo can't reproduce, or whose members don't all map (below) | `@opaque` too |
| `typedef T N;` | `typealias N = T`, with the exceptions below |
| `union U` | `@c union U` |
| `enum E { A, B }` | `@c enum E: R`, a form only imports make, with `.A`, `.B`, **open** by default |
| anonymous `enum { A = 1 };` | a `const` of its underlying type per enumerator, and a field or variable of that enum has its underlying type |
| function | `unsafe func` with the same signature, unless it declares a calling convention other than the platform's default, such as `__vectorcall`, `ms_abi` or `pcs`, which isn't imported |
| `static const` variable of an integer, floating-point or `bool` type with a constant initializer | a `const`, as a literal macro is |
| any other variable, `extern T v;` or defined in the header | a global of type `T`, accessed only inside `unsafe`, as a bare global `var` is ([07](../07-concurrency/global-state.md#global-state)). An `_Atomic`, `_Thread_local` or `volatile` variable isn't imported |
| function pointer `R (*)(A)` | `(@c (A) -> R)?`, nullable with null as its niche, or `@c (A) -> R` when annotated `_Nonnull` or inside an `NS_ASSUME_NONNULL`-style region |
| variadic function | callable with the variadic arguments below |
| `#define N 16` (literal) | `const N: CInt = 16` (below) |
| `#define F (1u << 3)` (another integer constant expression) | a `const` of the value and type C gives it, as the alias of that type: here a `CUInt` of 8 |
| `#define` function-like macros, and other macros | Not imported |
| `static inline` functions | Imported and called |

**Several rows of the table have rules of their own:**

- **C's standard integer types.** These type aliases stand for C's standard integer types. Each is the `IntN` or `UIntN` with its C type's size and signedness on the target:
    - `CChar` for `char`, `CSignedChar` for `signed char` and `CUnsignedChar` for `unsigned char`;
    - `CShort` and `CUShort` for `short` and `unsigned short`;
    - `CInt` and `CUInt` for `int` and `unsigned`;
    - `CLong` and `CULong` for `long` and `unsigned long`;
    - `CLongLong` and `CULongLong` for `long long` and `unsigned long long`.

  So `CChar` is `Int8` or `UInt8` as the target's `char` is signed or not, and `CLong` is `Int32` on Windows, whose `long` is 32 bits, and `Int64` on macOS and Linux. An error that names a value's type names the alias where the program wrote one, as in `a CInt doesn't widen to an Int8`.
- **C's size types.** `size_t` and `uintptr_t` import as `UInt`, and `ptrdiff_t` and `intptr_t` as `Int`, with no alias of their own. C's `size_t`, `ptrdiff_t`, `intptr_t` and `uintptr_t` are as wide as the target's pointers ([11](../11-compilation-model.md#what-a-target-must-provide)), and so are `Int` and `UInt` ([04](../04-types/numbers-and-math.md#numbers)). So a size or a count passes between Rayo and C with no conversion written, on every target:

    ```rayo
    // C: void platform_upload(const float* data, size_t count);
    //    size_t platform_queued(void);
    unsafe { platform_upload(samples.baseAddress, samples.count) }   // a count is a UInt, as a size_t is
    let queued: UInt = platform_queued()                             // fine on every target
    ```
- **Flexible array members.** A struct `S` with a flexible array member `T data[]` imports without the member, as a `TrailingArray` header. Its `unsafe` static function `trailing(at:count:)`, called with a `p: *S` and a count `n`, gives a `mutable &[T]` at the member's offset from `p`, without lending the struct:

    ```rayo
    // C: struct Packet { uint32_t len; uint8_t data[]; };
    var bytes = unsafe Packet.trailing(at: p, count: n)   // a 'mutable &[UInt8]' of n elements at data's offset
    ```

  Its caller promises what 10 asks of a reference made from a raw pointer ([10](../10-errors-and-safety/unsafe-code.md#what-unsafe-code-upholds)):
    - `n` valid elements there, aligned for `T`;
    - nothing else reaching them for as long as the reference lives, a whole-struct write at `p` included, since they may share its tail padding.

  Rayo-allocated instances use `TrailingArray<S, T>` when the member's offset is a multiple of `T`'s alignment, since only then can the elements be both where C reads them and aligned ([04](../04-types/data-layout.md#a-header-and-trailing-elements-trailingarray)).
- **Structs and unions that import as `@opaque`.** An **`@opaque` type** is an imported struct or union that Rayo uses only behind a pointer, since it doesn't know or can't map its layout. A struct the reading only declares imports as one (above). A struct or union also imports as one when Rayo's layout rules, with `@layout(.packed(n))` and `@align(n)`, can't reproduce its members' offsets, size and alignment, as with an `_Alignas`, `aligned` or `packed` member. So does one whose members don't all map, as with an `_Atomic` member. A function that passes such a type by value, or a variable of that type, isn't imported, since an `@opaque` type is usable only behind a pointer.
- **Typedefs.** A typedef of a type `T` imports as a `typealias` of `T`, except for these:
    - a typedef that names a tagged type by its own tag, which adds nothing;
    - the first typedef that names an untagged type, which names the type itself ([above](#the-identity-of-an-imported-type));
    - a typedef whose attribute changes `T`'s size, alignment or representation, such as `aligned`, `packed`, `mode` or `vector_size`, which isn't imported unless it is one of the vector types above.
- **Variadic functions.** A variadic function is callable with variadic arguments that C's default argument promotions leave as they are, each with a C representation:
    - an integer at least as wide as `CInt`, signed or not;
    - a `Double`;
    - a pointer.

  The promotions would change a `Float` or a narrower integer, so the code converts one explicitly first, as in `Double(x)` or `CInt(x)`. A variadic function converts to no function type, and an `extern(c) func` can't declare one.
- **Literal macros.** A macro defined as a single literal imports as a `const`, usable as an array length or in a `static if` condition. Its value is the C literal's, so an octal literal reads as octal, and a `float` literal's value is rounded to `float`. A negated or parenthesized literal counts as one. Its type follows the type C gives the literal, suffix included. For an integer or character literal, it is the alias of that C type, such as `CInt` or `CUInt`. For a floating-point literal, it is the type that C type imports as, such as `Float` or `Double`, and for a string literal `static &Text`:

    ```c
    #define MAX_PADS 16          // const MAX_PADS: CInt = 16
    #define MODE 0644            // a CInt of 420: 0644 is octal
    #define LOW (-1)             // a CInt: a negated, parenthesized literal counts as one
    #define SLOTS 16u            // a CUInt
    #define MASK 0xFFFFFFFF      // a CUInt
    #define SEP ','              // a CInt, the type C gives a character literal
    #define SCALE 0.1f           // a Float, its value rounded to float
    #define RATE 0.1             // a Double
    #define TITLE "Rayo"         // a static &Text
    ```

**A C type the table doesn't map isn't imported.** Such types include:

- `long double`, `_Complex`, `__int128` and `_BitInt(N)`;
- a vector type other than those above;
- a function pointer type with a calling convention other than the platform's default.

**A function, typedef or variable that uses such a type isn't imported either, except through a data pointer.** A pointer to such a type imports as a pointer to `Void`:

```c
long double lerp(long double a, long double b, long double t);   // not imported
void clear(long double* p);                                       // imported, with a *Void? parameter
```

**An import compiles only the header's `static` definitions that its module reaches**, each with internal linkage:

- the `static` and `static inline` functions its module calls or converts to a `@c` pointer;
- the `static` variables its module uses;
- every such definition that these reach.

**Any other definition in a header, of a function or a variable, imports as a declaration alone.** So an import adds no symbol to the program and runs no C when it loads. A library's code comes from linking the library ([below](#declaring-c-functions)).

### Structs, unions and enums

```rayo
// C: struct Pad { uint32_t id; uint32_t buttons : 16; uint32_t trigger : 8; };
var pad = Pad()                                  // safe: all-zero bytes are a valid value of every field
pad.buttons = 0x3                                // a generated accessor writes the bitfield
join({ pad.id = 1 }, { pad.buttons = 2 })        // fine: 'id' isn't a bitfield, so it is a separate place
join({ pad.buttons = 1 }, { pad.trigger = 2 })   // error: adjacent bitfields are one memory location, one place
```

**The rules below say how Rayo code builds and uses an imported struct, union or enum.**

**Copies.** A C type has no destructor and owns nothing outside its bytes, so every imported struct, union and enum is copyable ([01](../01-values-and-ownership/moves-copies-destruction.md#copyable-types)). Only the enums are implicitly copyable ([01](../01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)):

- **Enums.** The language makes an imported enum, and a flag set, conform to `ImplicitlyCopyable`, since each is one integer of its underlying type. So `when stick` below copies `stick` with nothing written.
- **Structs and unions.** One is copyable with `copy`, but never implicitly copyable, since a struct or union conforms only by listing the protocol, and no author declares an imported type's copies cheap. So a place of one, such as `pad` above, writes its mark wherever a position takes it.

**Structs.** An imported struct's primary initializer takes the fields that reflection lists for it ([09](../09-compile-time/reflection.md#what-reflection-can-read)), in order, each labeled by its name and an anonymous union or struct member unlabeled, so `T.construct` builds one too. It also gets a zero-initializing `init()` when all-zero bytes are a valid value of every field, and an `unsafe` one otherwise, as when a field is a `_Nonnull` pointer.

**Bitfields keep the layout the target ABI gives them: each holds a run of bits in a storage unit.** So a bitfield differs from other fields in these ways:

- **Type.** A bitfield has its declared type, except an enum-typed one whose enumerators don't all survive the round trip through the field's width and the target ABI's signedness, which has the enum's raw integer type.
- **Access.** A bitfield is a value property: its generated `get` reads it into a temporary, and its `set` writes one back ([02](../02-views-and-dependencies/place-and-value-properties.md#value-properties-get-and-set)). A read or a write touches only the bytes that hold its memory location's bits, since another thread may write a neighboring field or memory location at the same time ([01](../01-values-and-ownership/exclusivity.md#which-places-overlap)). A write of a value that doesn't fit the width panics where overflow checks are on, and keeps its low bits where they are off, as an unlabeled integer conversion does ([04](../04-types/numbers-and-math.md#conversions)). A read of a signed bitfield sign-extends.
- **Places.** A **memory location** is a maximal run of adjacent nonzero-width bitfields, even across storage units, and a non-bitfield member or a zero-width bitfield ends one. The bitfields of one memory location are **one place** for exclusivity, since writing one can change another ([01](../01-values-and-ownership/exclusivity.md#which-places-overlap)). So `buttons` and `trigger` above are one place.
- **Padding.** The bits of a storage unit that no named member covers, and an unnamed bitfield's bits, are padding, which C leaves indeterminate even after initialization ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)). So `Pad`, whose second storage unit has 8 bits no bitfield covers, isn't padding-free. A bitfield member of a union fills only its own bits, so a union such as `Reg` isn't padding-free either:

    ```c
    union Reg { uint32_t en : 1; uint32_t raw; };   // 'en' fills one bit of 32: not padding-free
    ```

- **No niche.** A bitfield never gives an optional its niche, since its width may leave no room for the `nil` value ([04](../04-types/enums.md#optionals)).
- **Plain data.** A bitfield counts as its type for `Pod`, except a one-bit `bool`, which has no invalid value although `Bool` isn't `Pod` ([04](../04-types/data-layout.md#plain-data-pod-and-bit-casts)).

**Unions.** An imported union, named or an anonymous member whose members the enclosing struct shows directly, follows [04](../04-types/enums.md#untagged-unions).

**Enums.** An imported enum's underlying integer type, the `R` of `@c enum E: R`, is the one the header fixes, as a C23 header can, or else the one the target ABI gives it.

```c
enum Team : uint32_t { TEAM_RED, TEAM_BLUE };    // C23 fixes the underlying type: @c enum Team: UInt32
```

**An enum whose fixed underlying type is `bool` has none**, since `Bool` isn't an integer type, and imports as an anonymous enum does: a `Bool` constant per enumerator, with `E` a `typealias` for `Bool`.

**How an enum imports depends on what its header declares:**

- **An imported enum is open unless its header declares it closed.** C lets an enum object hold any value of its underlying type, so every `R` is a valid `E`, `E(rawValue:)` never fails, and a `when` over it needs an `else` arm:

    ```rayo
    // C: enum Stick { STICK_LEFT, STICK_RIGHT };
    when stick {
        .STICK_LEFT  { moveCamera() }
        .STICK_RIGHT { aim() }
        else         {}              // required: 'stick' may hold any value of its underlying type
    }
    ```

- **Closed enums.** An enum the header declares closed, with `__attribute__((enum_extensibility(closed)))`, imports as a Rayo enum does: it holds only its cases, so `E(rawValue:)` fails on any other value and a `when` that covers every case needs no `else` arm.
- **Flag enums.** A flag enum (`__attribute__((flag_enum))`) imports as a flag set: a struct holding a `rawValue` of the underlying type, with these members:
    - a static constant per flag;
    - an `init()` of no flags;
    - `==`;
    - the bitwise operators `|`, `&`, `^` and `~` between flag sets;
    - `contains(_:)`.
- **Shared values.** Enumerators that share a value name one value: the first imports as a case, and each later one as a static constant equal to it.

## Declaring C functions

```c
// deadzone.c: the program's own C, which a C compiler builds apart from the Rayo modules
#include "platform.h"
float pad_deadzone(float v) { return PLATFORM_PAD_DEADZONE(v); }   // wraps a function-like macro, which doesn't import
```

```rayo
extern(c) func pad_deadzone(_ v: Float) -> Float   // declared to Rayo; unsafe to call
```

**An `extern(c) func` declares a C function that no imported header declares**, such as one in the program's own C code, so Rayo code can call it. Its parameter and result types have C representations, and pass as an `@export` function's do ([Calling Rayo from C](calling-rayo-from-c.md#calling-rayo-from-c)). Calling it is `unsafe`, as every call to C is.

**The declaration is an unverified promise that a library or object file the build links defines a C function of that name and signature** ([10](../10-errors-and-safety/unsafe-code.md#unverified-promises)). The compiler can't check it, since it never sees that function's source.

**A C name is one C symbol, so its declarations agree on its types.** Two `extern(c) func`s of one name in one module are a compile error, since the second adds nothing. A module may declare a C function that another module, such as std's prelude ([11](../11-compilation-model.md#the-prelude)), declares too, with the same parameter and result types. The two are one C function, which each module calls under its own declaration's name and labels. A declaration with other types is a compile error, since one C function takes one set of types.

```rayo
// std's prelude declares POSIX's write as 'write(_: CInt, _: *UInt8, _: UInt) -> Int'
extern(c) func write(_ fd: CInt, _ bytes: *UInt8, _ count: UInt32) -> Int   // error: its count is a UInt to std
```

**An `extern(c) func` whose name starts with `_Y` is a compile error.** Every Rayo function that `@export` doesn't name compiles to a symbol that starts with `_Y` ([Calling Rayo from C](calling-rayo-from-c.md#calling-rayo-from-c)). So a C function of such a name could take a Rayo function's symbol, and a call meant for one would reach the other. C reserves names that start with an underscore and a capital letter for its own implementation, so no C program or portable library defines one.

```rayo
extern(c) func _Y4mainF4tickE()   // error: a Rayo function's symbol could be this name
```

**A C function's code comes from what the build links, except the `static` definitions that an import compiles itself ([above](#what-imports-as-what)).** A program's own C code is compiled apart from its Rayo modules, by a C compiler such as `cc`, and the compiler links the object files and libraries the build gives it ([09](../09-compile-time/attributes-and-runtime-data.md#what-a-build-declares)). That holds for an `extern(c) func` and for the functions an imported header declares alike.
