# Numbers and math

[04 · Types](../04-types.md)

Numeric types have fixed representations, so their range, overflow and conversions can be specified exactly. SIMD values apply operations to several numbers at once, with their own layout and comparison rules.

## Numbers

**Integers are fixed-width and two's complement, and floating-point numbers are IEEE 754 binary floats.**

```rayo
let hp = 100               // Int
let elapsed = 0.0          // Double: nothing gives the literal another type
let step: Float = 0.5      // Float, from the annotation
let dir: Vec3 = [0, 0, 1]
let move = dir * 0.25      // 0.25 is a Float, from the other operand
let bad = dir * elapsed    // error: 'elapsed' is a Double, and a Double never narrows implicitly
let small: UInt8 = 200
let wide: Int16 = small    // widening: every UInt8 fits in an Int16
```

| Type | Size | Notes |
| --- | --- | --- |
| `Int`, `UInt` | the target's pointer width, such as 16, 32 or 64 bits | `Int` is the default integer type |
| `Int8` … `Int64`, `UInt8` … `UInt64` | as named | |
| `Float` | 32-bit | |
| `Double` | 64-bit | The default floating-point type |
| `Half` | 16-bit | |
| `Bool` | 1 byte | |

**`Int` and `UInt` are as wide as the target's pointers**: 16 bits on a microcontroller such as an AVR, 32 bits on a 32-bit target and 64 bits on a 64-bit one ([11](../11-compilation-model.md#what-a-target-must-provide)). Sizes, counts and indexes are `Int`s and `UInt`s, so each spans exactly the memory the target can address, and no target pays for an index wider than its pointers. C's size types have the same width, so `size_t` imports as `UInt` and `ptrdiff_t` as `Int` ([08](../08-c-interop/imports-and-declarations.md#what-imports-as-what)).

**An `Int`'s range, and the point where its arithmetic overflows, follow the target.** A computation that fits in 64 bits but not in 32 overflows on a 32-bit target only. A literal that fits only a wider `Int` is a compile error where `Int` is narrower, as `let n = 100_000` is where it is 16 bits. Where overflow checks are on, that is a panic there, never a different value ([Integer overflow, division and shifts](#integer-overflow-division-and-shifts)). A value that must have one width on every target, such as a field of a file format, takes a type of that width, such as `Int64`.

**Every number type and `Bool` is implicitly copyable**, since each is one machine value. So taking one from a place copies it with no `copy` written, as `let n = e.hp` does ([01](../01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)).

**A number literal takes its type from its context**, whether it is written in decimal, hexadecimal, octal or binary, or with an exponent: `1_000`, `0xFF`, `0o17`, `0b1010`, `1e-3` ([Literals](collections.md#literals)).

### Conversions

```rayo
let a: Int16 = 300
let b: Int32 = a                 // Int16 to Int32 loses nothing, so it is implicit
let c: Float = a                 // every Int16 is exact in a Float
let d: Int = a                   // error: Int's width follows the target, so nothing widens to it
let e = Int(b)                   // Int32 to Int: explicit, and checks that the value fits
let f = Int32(truncating: e)     // may drop bits: explicit
let g = Float(e)                 // may round: explicit
let h: Int64 = e                 // error: Int widens to no type, though Int64 is as wide on a 64-bit target
```

**The only implicit numeric conversion is lossless widening along a fixed order.** Lossless means that the target type holds every value of the source exactly, so the conversion loses nothing. The order is fixed, so the conversion never makes the type checker search. It runs:

- from a signed integer type to a wider one, along `Int8 → Int16 → Int32 → Int64`, and from an unsigned one along `UInt8 → UInt16 → …`;
- from an unsigned integer type to a strictly wider signed one;
- from a floating-point type to a wider one, along `Half → Float → Double`;
- from an integer type of at most 16 bits to `Float`, and of 32 bits to `Double`, each of which holds its every value exactly: `Int8`, `Int16`, `UInt8` and `UInt16` to `Float`, and `Int32` and `UInt32` to `Double`.

**`Int` and `UInt` take no part in the order: no type widens to them, and they widen to none.** Their width follows the target, and one program builds for targets of every pointer width, so whether a widening to or from them is lossless would change with the target. Each conversion between them and another number type is explicit, as `Int(b)` and `Int64(e)` are, and so is one between `Int` and `UInt`. Only the fixed-width types widen, since only their widths are the same on every target.

**Every other conversion between number types is explicit.** Each explicit form says what it does with a value the target type can't hold exactly. Together they have a defined result for every input but one (below):

- **Between integer types.** The unlabeled form, such as `Int32(x)`, checks that the value fits. It panics where overflow checks are on, and keeps the low bits where they are off ([10](../10-errors-and-safety/checks-and-build-modes.md#the-checks)). The `truncating:` form always keeps the low bits, and the `clamping:` form saturates.
- **From a floating-point value.** `Int(f)` rounds toward zero, and panics in every build on a value it can't convert ([below](#float-to-integer-panics)). It panics even where overflow checks are off, since targets' conversion instructions disagree on those inputs. `Int(clamping: f)` saturates, and maps NaN to `0`.
- **To a floating-point type.** `Float(d)` of an `Int`, `Float(x)` of a `Double` and `Half(f)` of a `Float` round to nearest. An out-of-range value becomes an infinity of its sign, as IEEE 754 defines.

**The one input without a defined result is NaN or an out-of-range value, converted from a float to an integer inside an `unchecked` block**, which removes the conversion's check ([10](../10-errors-and-safety/checks-and-build-modes.md#unchecked-blocks)). Unchecked, that conversion's failure is undefined behavior ([10](../10-errors-and-safety/checks-and-build-modes.md#the-checks)).

#### Float-to-integer panics

**An unlabeled float-to-integer conversion panics with one of two texts, since each names a different bug:**

- `float to integer conversion of NaN`, where the value is NaN;
- `float to integer conversion out of range`, where it is an infinity or its integer part doesn't fit the integer type.

A negative value whose integer part isn't 0 never fits an unsigned type, so `UInt` of it is out of range.

```rayo
let x = -2.9
let zero = 0.0
let a = Int(x)                  // -2: rounds toward zero
let b = UInt(x + 2.5)           // 0: about -0.4, which rounds toward zero to 0
let c = UInt(x)                 // panics: float to integer conversion out of range
let d = Int(zero / zero)        // panics: float to integer conversion of NaN
```

### Integer overflow, division and shifts

```rayo
func step(_ x: Int32, _ n: Int32) {
    let a = x + 1       // panics on overflow where overflow checks are on (10), wraps where they are off
    let b = x &+ 1      // always wraps
    let c = x +| 1      // saturates at Int32.max
    let d = x << n      // defined for every n: 0 once n reaches 32, a right shift for a negative n
    let e = x / n       // panics when n is 0, in every build
}

func pack(_ b: UInt8, _ n: Int, _ bit: UInt8) {
    let s = b << n                  // a UInt8: a shift has the type of the value it shifts
    let mask: UInt64 = 1 << bit     // the annotation, not 'bit', gives the 1 its type
}
```

**Every integer operation has a defined result for every operand, in every build and on every target.** The one exception is a division or remainder by zero inside an `unchecked` block, which removes its check ([10](../10-errors-and-safety/checks-and-build-modes.md#unchecked-blocks)).

- **Overflow.** `+ - *` and unary `-` panic on overflow where overflow checks are on, and wrap where they are off. A wrapped result is a wrong value but never an invalid one, and the next bounds check still catches a wrong index. So the overflow check is a diagnostic check, which a build or a scope may turn off ([10](../10-errors-and-safety/checks-and-build-modes.md#check-levels)). The wrapping operators `&+ &- &*` always wrap, and the saturating operators `+| -| *|` saturate.
- **Division.** `/` rounds toward zero, and `a % b` has `a`'s sign. `%` takes integers alone ([below](#floating-point)). Division and remainder by zero panic in every build, since, unchecked, their failure is undefined behavior ([10](../10-errors-and-safety/checks-and-build-modes.md#the-checks)). `Int.min / -1` overflows in every signed width, and follows the overflow rule: it wraps to `Int.min` where checks are off. `Int.min % -1` is `0` in every build.
- **Shifts.** The count may be of any integer type, and the result has the shifted value's type, so neither operand widens to the other: `b << n` above is a `UInt8`. The other shift rules fix the type of an untyped value, and the result of every count:
    - An untyped shifted value never takes its type from the count. It takes the expected type, else its default, `Int`. So `mask` above shifts a `UInt64`, not a `UInt8` that then widens.
    - `>>` is arithmetic on a signed type and logical on an unsigned one.
    - A negative count shifts the other way: `x << -n` is `x >> n`.
    - A count whose magnitude is at least the bit width, `Int.min` included, shifts every bit out. That gives `0`, or all ones for a right shift of a negative value.
    - A left shift drops bits past the top whatever the sign, so it never overflows.
    - The masking shifts `&<<` and `&>>` use only the count's low bits, `count & (bitWidth - 1)`, as an unsigned amount.

**Prefix `-` belongs to the signed integer types and the floating-point types alone.** Negating an unsigned value overflows for every value but 0, so `-u` on a `UInt` is a compile error rather than a panic when the program runs. A `-` on an untyped value other than a literal, such as `-(1 + 2)`, is untyped too and takes the type its context gives it, which must then be signed. A `-` on a literal is part of the literal, so the literal's own check decides whether it fits ([Literals](collections.md#literals)):

```rayo
func flip(_ i: Int, _ u: UInt) {
    let a = -i              // an Int, which overflows only for Int.min
    let b = -u              // error: '-' needs a signed operand, found UInt
    let c: UInt = -(1 + 2)  // error: '-' needs a signed operand, found UInt
    let d: UInt = -(1)      // error: the literal doesn't fit in a UInt
}
```

**An integer operation that the target's processor has no instruction for is computed another way: by a sequence of instructions, or by a software routine where none serves, with the result this section gives.** A 64-bit addition on a 32-bit processor, such as of two `Int64`s, takes a few instructions. Any division on a Cortex-M0, and a 64-bit division on many 32-bit processors, take a software routine. So the hardware changes how long an integer operation takes, never its result, as it does for a floating-point one ([below](#floating-point)).

**`x.trailingZeroCount` is the number of zero bits below `x`'s lowest set bit, as a `UInt`**, for every integer type. When `x` is 0 it is the bit width, so `UInt64(0).trailingZeroCount` is 64.

### Floating point

```rayo
let p = a * b + c       // rounds twice, after * and after +: never fused into one multiply-add
let q = (a + b) + c     // never reassociated into a + (b + c), which can round differently
let r = fma(a, b, c)    // a * b + c rounded once: fused, because the code names fma
```

**Every `Half`, `Float` and `Double` operation, and every floating-point `Simd` lane operation, is one IEEE 754 operation rounded to its own type, in every build.** Nothing is kept in wider precision, contracted, as a multiply and an add are into one fused multiply-add, reassociated or otherwise rewritten. Subnormals are never flushed to zero. So `+ - * /`, `fma`, square root, comparisons and conversions are bit-identical on every target, toolchain and build. Two things are left open: which NaN a NaN result is, and the results of functions that IEEE 754 doesn't require to be correctly rounded, such as `sin`.

**Bit-identical results let a program compare a floating-point result exactly with one computed on another machine, or by another build.** A compiler that fused or reordered operations would change results between targets, toolchains and build modes, so a result checked in a debug build could differ in a release build. Programs of many kinds rely on exact results:

- **Reproducible science.** A computation that another team reruns on other hardware gives the same numbers, to the last bit.
- **Financial computation.** A pricing or risk model gives the same figure on every server that runs it, and when an audit reruns it later.
- **Deterministic tests and replays.** A test compares its output with a recorded result exactly, and a replay of recorded inputs reaches the recorded state.
- **Distributed consensus.** Replicas that each compute a state from the same inputs agree on it. They agree on its hash too, once each replaces every NaN with one canonical NaN, since which NaN a result is stays open.
- **Lockstep simulation.** Machines on different platforms run one simulation from the same inputs, and compare a hash of its state at each step. Each makes its NaNs canonical before it hashes, as replicas do.

**Floating-point types have no `%`.** A float's remainder has two common meanings: the truncated remainder, which C's `fmod` gives and whose quotient rounds toward zero, and IEEE 754's `remainder`, whose quotient rounds to nearest. `%` can't say which one it means, so each is a named function, which the spec leaves to std ([11](../11-compilation-model.md#what-the-spec-defines)).

```rayo
let r = 7.5 % 2.0       // error: '%' takes integers
```

**`fma(a, b, c)` computes `a * b + c` with a single rounding, as IEEE 754's `fusedMultiplyAdd` does.** That makes it one correctly rounded IEEE 754 operation, under the rule above. The compiler never fuses `a * b + c` itself, so code that wants one rounding, or a target's fused multiply-add instruction, names `fma`.

**`fma` is a prelude function that the language builds in** ([11](../11-compilation-model.md#the-prelude)). So it runs in a `const` initializer, which calls no C function, and gives the bits it gives at run time ([09](../09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const)). It is one generic function, which owns copies of its operands, as the free `min` does ([05](../05-protocols-generics-and-closures/operators.md#equality-and-ordering)). Each operand is a number or a vector of numbers, which a call copies with nothing written where it is implicitly copyable ([01](../01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)):

```rayo
func fma<T>(_ a: T, _ b: T, _ c: T) -> T    // T: Half, Float, Double, or a Simd of one of them
```

**`T` binds as any generic call's type parameter does** ([05](../05-protocols-generics-and-closures/operators.md#operators)): to the type the typed arguments widen to, else to the expected type, else to the literals' default, as an array literal's elements take one. `T` must then be `Half`, `Float`, `Double`, or a `Simd` of one of them, and any other type is a compile error. So `fma(1, 2, 3)` is an error, since `T` is then `Int`. A type parameter is none of those types, so generic code calls `fma` only on a concrete floating-point type, or on a `Simd` of one with a generic `N`. `fma` is builtin, so no protocol states that constraint. A vector `T` works lane by lane ([SIMD and math](#simd-and-math)).

```rayo
let s = fma(h, f, f)                  // h is a Half and f a Float: h widens, and T is Float
let t = fma(0.1, 3.0, -0.3)           // only literals: T is Double, their default
let u: Float = fma(0.1, 3.0, -0.3)    // the expected type makes T a Float
```

**A floating-point operation that the target's processor lacks, or would give a different result for, such as by flushing a subnormal to zero, is computed another way.** It runs in software where the processor offers no other way, with the result this section gives. On a target without a fused multiply-add instruction, `fma` still rounds once, never as a multiply and an add that each round, and on a processor without floating-point hardware, such as a Cortex-M0, every operation runs in software. So the hardware changes how long an operation takes, never its result.

```rayo
let lo = min(x, Float.nan)              // NaN: min passes a NaN on
let lowest = minNumber(x, Float.nan)    // x: minNumber skips a NaN
let z = min(-0.0, 0.0)                  // -0.0, which counts as less than +0.0
```

**`Half`, `Float` and `Double` witness `Comparable`'s `min` and `max` methods with IEEE 754-2019's `minimum` and `maximum`** ([05](../05-protocols-generics-and-closures/operators.md#equality-and-ordering)). The free functions `min(a, b)` and `max(a, b)`, generic code over `Comparable & Copyable` and a vector's lane-wise forms all call those witnesses ([SIMD and math](#simd-and-math)):

- if either operand is NaN, the result is NaN, and which NaN is left open, as for every NaN result;
- `-0` counts as less than `+0`.

So a NaN propagates instead of disappearing silently. Both operations are also commutative and associative, so a reduction's result doesn't depend on the order in which it combines lanes ([Reductions](#reductions)).

**`minNumber` and `maxNumber` are IEEE 754-2019's `minimumNumber` and `maximumNumber`**, which order `-0` and `+0` as `min` and `max` do but ignore a NaN operand. They return the other operand, and NaN only when both are NaN. They are commutative and associative too. So `min` and `max` never lose a NaN unnoticed, and code that marks missing values with NaN asks to skip them by naming `minNumber` or `maxNumber`.

**C or `unsafe` code that changes its thread's floating-point environment, such as to flush subnormals or trap on an invalid operation, makes every floating-point result on that thread the platform's until the environment is restored.**

## SIMD and math

**The language builds in `Simd<T, N>`, the vectors that map to the target's vector hardware, and `std.math` builds the rest in ordinary Rayo:**

```rayo
let v: Vec3 = [1, 2, 3]
let w = v * 2 + Vec3(repeating: 1)        // element-wise, with the scalar broadcast to every lane
let n = cross(v, w).normalized            // std.math

var a: Vec4 = [1, 5, 3, 7]
a.xz = v.xy                               // swizzles: read any lanes, assign lanes that don't repeat
let lo = select(a < Vec4(repeating: 4), a, Vec4.zero)   // a comparison gives a Simd<Bool, 4> mask
if (a < Vec4(repeating: 8)).all { … }     // 'all' reduces the mask to one Bool
```

**The same type serves any data that one operation can handle several of at once.** A 3D position is a vector of 3 floats, and 64 bytes of text scanned for a delimiter are one `Simd<UInt8, 64>`, compared in one operation ([Masks](#masks)).

**A `Simd<T, N>` is `N` lanes of one type, which its operators work on lane by lane:**

- **Lane types.** `Simd` is the builtin `Simd<T: SimdLane, let N: UInt>`. Its lanes are of a number type, or of `Bool` for [masks](#masks), the types that conform to `SimdLane` (below).
- **Lane counts.** `N` is any power of two from 1 to 64, or 3. Masks set the limit of 64 ([below](#masks)). `std.math`'s `Vec2`, `Vec4` and `IVec2` are aliases of `Simd<Float, 2>`, `Simd<Float, 4>` and `Simd<Int32, 2>`.
- **In generic code.** Generic code that names `Simd<T, N>` for its own `T` states `T: SimdLane`, as `reversed` does ([below](#shuffles-and-swizzles)). A lane count it doesn't fix is checked at each instantiation ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#checking-generic-code)).
- **Moving lanes.** Any operation that only moves lanes works for every `T: SimdLane`, generic or not: indexing and lane assignment, array literals, the initializers from lanes and `repeating:`, loads and stores, `select`, shuffles and swizzles. Operations that compute with lanes, such as arithmetic, comparisons, conversions and [reductions](#reductions), need a concrete `T`.
- **Operators.** A scalar operand broadcasts to every lane, on either side: `v * 2`, `2 * v`. A comparison gives a mask ([below](#masks)). Integer lanes follow the integer rules ([above](#integer-overflow-division-and-shifts)) lane by lane, so `v / w` panics when any lane of `w` is 0.
- **`min` and `max`.** `a.min(b)` and `a.max(b)` of two vectors work lane by lane, and so do the vector forms of the free `min(a, b)` and `max(a, b)`, each lane through its type's `Comparable` witness. The methods borrow their argument, the free functions take copies, and all of them return a new vector. So integer lanes compare by value and floating-point lanes as [above](#floating-point). `minNumber` and `maxNumber` of two floating-point vectors work lane by lane too. The reductions `v.min()` and `v.max()` take no argument, which tells them apart ([below](#reductions)).
- **`fma`.** `fma(a, b, c)` of three floating-point vectors of one type works lane by lane, and rounds each lane once, as the scalar `fma` does ([above](#floating-point)). It returns a new vector. A scalar and a vector can't bind one `T`, so a scalar operand doesn't broadcast as it does for an operator: code passes a vector made with `repeating:` instead, such as `Vec4(repeating: s)`.
- **Lanes are never referred to.** A lane is read and assigned by swizzle or by index, as a value, and `v[i]` panics when `i` is out of range. No reference reaches a lane, so a vector lends nothing of its own bytes ([02](../02-views-and-dependencies/dependency-projection-and-results.md#shallow-values)).
- **Making a vector.** A vector comes from an array literal, such as `[1, 2, 3, 4]`, from `Vec4.zero` or `Vec4(repeating: 1)`, or from `Simd<T, N>(a, b, …)`. That initializer takes its `N` lanes in order, unlabeled, as copies, since every lane type is implicitly copyable, as `Vec2(x, y)` and `IVec2(1280, 720)` show.
- **Converting lanes.** `Simd<U, N>(converting: v)` converts each lane of `v` as the unlabeled scalar conversion `U(x)` does ([Conversions](#conversions)). A widening conversion is exact, and any other rounds or checks each lane, and panics where `U(x)` would.
- **Truncating and clamping.** `Simd<U, N>(truncating: v)` and `Simd<U, N>(clamping: v)` apply `U(truncating: x)` and `U(clamping: x)` to each lane, with the scalar rules. So they exist where those forms do: truncating between integer types, and clamping to an integer type from an integer or floating-point one.
- **Masks don't convert.** A mask has no numeric lanes to convert, so code that wants numbers writes `select(mask, ones, zeros)`.
- **Loads and stores.** `Simd<T, N>(loading: data, at: i)` reads `N` lanes from a `&[T]`, starting at element `i`, and `v.store(into: mutable out, at: i)` writes them into a `mutable &[T]` there ([Runs of elements](collections.md#runs-of-elements)). Neither needs any alignment, since ordinary data is laid out for its elements, not for vectors. A 3-lane load or store touches 3 elements, never the padding lane.
- **Bounds.** A load or a store panics when `i + N` exceeds the run's count, as indexing does. It is a bounds check, which only an `unchecked` block removes ([10](../10-errors-and-safety/checks-and-build-modes.md#unchecked-blocks)).

**Packing lanes into a narrower type says what happens to a lane that doesn't fit**, as a scalar conversion does:

```rayo
let wide: Simd<UInt16, 8> = [0, 200, 255, 256, 1000, 7, 65535, 128]
let packed = Simd<UInt8, 8>(clamping: wide)      // [0, 200, 255, 255, 255, 7, 255, 128]
let low = Simd<UInt8, 8>(truncating: wide)       // [0, 200, 255, 0, 232, 7, 255, 128]
let checked = Simd<UInt8, 8>(converting: wide)   // panics where overflow checks are on: 256 doesn't fit
```

**`SimdLane` is the prelude's marker protocol for the types a lane may hold.** It refines `Copyable` and `Sendable`, and every `T: SimdLane` also meets `T: ~Scoped` ([02](../02-views-and-dependencies/scoped-values.md#generic-code-and-scoped)). Only the language gives conformances to it: the number types and `Bool` conform, and declaring a conformance to it is a compile error ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#conformances)). So generic code may treat every `T: SimdLane` as copyable, `Sendable` and unscoped, and copy lanes freely.

**`Simd` operations never become calls at run time, in any build**, since they are builtin. The exception is an operation that the target's processor lacks, or would compute with a different result, which may call a software routine that gives the result this chapter defines. Such operations include:

- `fma` on a processor without a fused multiply-add instruction, such as core WebAssembly, and every floating-point operation on one without floating-point hardware ([Floating point](#floating-point));
- an integer operation that only a software routine serves, such as any division on a Cortex-M0, or a 64-bit division on many 32-bit processors ([Integer overflow, division and shifts](#integer-overflow-division-and-shifts)).

A library type gets the same by declaring its operations `@inline` ([11](../11-compilation-model.md#functions-that-are-never-calls-inline)), as `std.math`'s `Vec3` does.

**A target splits a vector wider than its vector registers into parts that fit**, and runs each operation on each part. Every lane gets the same result either way, since a lane operation reads only its own lanes, and a reduction combines lanes in its own fixed order ([Reductions](#reductions)). A shuffle's permutation is fixed at compile time, so the target lowers it to its own lane moves across the parts. So every lane count works on every target, with more instructions where the registers are narrower.

### Vector layout

**A vector's lanes lie end to end, and its alignment is the smaller of its size and 64 bytes, on every target:**

| Type | Size | Alignment |
| --- | --- | --- |
| `Simd<Float, 4>` | 16 bytes | 16 |
| `Simd<UInt8, 64>` | 64 bytes | 64 |
| `Simd<Float, 32>` | 128 bytes | 64 |
| `Simd<Bool, 16>` | 16 bytes | 16 |
| `Simd<Float, 3>` | 16 bytes, the last 4 padding | 16 |

So a vector's layout is the same on every target, and no vector asks for more than 64 bytes of alignment. A vector's C representation takes the same alignment ([08](../08-c-interop/calling-rayo-from-c.md#c-representations)).

**A vector of 16 bytes or less is implicitly copyable**, such as a `Vec4`, an `IVec2` or a `Simd<Float, 3>`, so taking one from a place copies it with no `copy` written. A wider one, such as a `Simd<UInt8, 64>`, is copied with `copy`, since only a copy that cheap is made silently ([01](../01-values-and-ownership/moves-copies-destruction.md#implicitly-copyable-types)).

**Only the 3-lane form has padding**: it takes the room of four lanes, and its last lane is padding ([below](#vec3-and-three-lane-vectors)).

**A mask stores each lane as a `Bool`, one byte of 0 or 1**, so `Simd<Bool, N>` has `Simd<UInt8, N>`'s size and alignment. A target that keeps masks as bits in a register converts a mask when it stores one.

### Shuffles and swizzles

A **shuffle** builds a vector from lanes of one or two vectors, picked by a list of lane indices known at compile time. So one operation writes any permutation, broadcast or interleave:

```rayo
let v: Simd<UInt8, 8> = [10, 11, 12, 13, 14, 15, 16, 17]
let w: Simd<UInt8, 8> = [20, 21, 22, 23, 24, 25, 26, 27]

let r = shuffle(v, [7, 6, 5, 4, 3, 2, 1, 0])          // [17, 16, 15, 14, 13, 12, 11, 10]
let b = shuffle(v, [2, 2, 2, 2])                      // a Simd<UInt8, 4>: lane 2, four times
let z = shuffle(v, w, [0, 8, 1, 9, 2, 10, 3, 11])     // [10, 20, 11, 21, 12, 22, 13, 23]
let bad = shuffle(v, [8, 0])                          // error: lane 8 of one 8-lane vector doesn't exist
```

**`shuffle(a, indices)` and `shuffle(a, b, indices)` take vectors of one type `Simd<T, N>` and an index list of type `[K of UInt]`:**

- **Picking lanes.** Lane `i` of the result is lane `indices[i]` of `a` followed by `b`. An index `j` below `N` picks lane `j` of `a`, and an index from `N` to `2N - 1` picks lane `j - N` of `b`, as `8` and up do in `z` above.
- **The result.** It is a `Simd<T, K>`, so `K` must be a lane count. It may differ from `N`, so a shuffle also takes some of a vector's lanes, or repeats them into a wider vector.
- **Compile-time indices.** The index list is a `const` argument, which the compiler evaluates as it does a `const` initializer ([09](../09-compile-time/constants-and-conditions.md#running-code-at-compile-time-const)). So an index outside the vectors is a compile error, and a shuffle never checks at run time.

**Any function that can run at compile time can compute an index list.** In generic code the list is evaluated at each instantiation, since it may depend on that instantiation's `N`. So an index out of range, or a count `K` that isn't a lane count, fails there ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#checking-generic-code)). A shuffle only moves lanes, so `reversed` works for every `T: SimdLane` ([above](#simd-and-math)):

```rayo
func reversedLanes<let N: UInt>() -> [N of UInt] {    // ordinary code, run by the compiler
    var lanes: [N of UInt] = .init(repeating: 0)
    for i in 0..<N { lanes[i] = N - 1 - i }
    return lanes
}

func reversed<T: SimdLane, let N: UInt>(_ v: Simd<T, N>) -> Simd<T, N> {
    shuffle(consume v, reversedLanes<N>())            // the list is computed for each N
}
```

**A swizzle is a property whose name lists up to four lanes among `x`, `y`, `z` and `w`**, which stand for lanes 0 to 3 of a vector of any lane count. A swizzle of 2 to 4 lanes is shorthand for a shuffle, and one of a single lane is `v[i]`:

- **Reads.** `v.zyx` is `shuffle(v, [2, 1, 0])`, and `v.xxxx` is `shuffle(v, [0, 0, 0, 0])`. `v.y` is `v[1]`, a `T`.
- **Writes.** A swizzle is assignable when no lane repeats. `v.xz = p` stores `p`'s two lanes into lanes 0 and 2 of `v`, as `v[0] = p[0]` and `v[2] = p[1]` would.
- **Missing lanes.** Naming a lane the vector doesn't have, such as `w` of a 3-lane vector, is a compile error. Where `N` is generic, it fails at the instantiation that lacks the lane ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#checking-generic-code)).

### Masks

A **mask** is a `Simd<Bool, N>`, one `Bool` per lane. A comparison of vectors gives one, whose lane `i` says whether the comparison holds in lane `i`. A delimiter scan loads 64 bytes at a time from any offset, compares them at once, and turns the mask into an integer to find the first match:

```rayo
func firstNewline(in bytes: &[UInt8]) -> UInt? {
    var i: UInt = 0
    while i + 64 <= bytes.count {
        let chunk = Simd<UInt8, 64>(loading: bytes, at: i)    // any offset: no alignment needed
        let hits = (chunk == 10).bits                         // a UInt64: bit k is set where byte i + k is a newline
        if hits != 0 { return i + hits.trailingZeroCount }
        i += 64
    }
    for j in i..<bytes.count {                                // the last bytes, fewer than 64, one at a time
        if bytes[j] == 10 { return j }
    }
    return nil
}
```

**Every mask, whatever made it, combines with other masks, chooses lanes, tests them and becomes bits:**

- **Combining.** `a & b`, `a | b` and `a ^ b` combine two masks lane by lane, as and, or and exclusive or, and `!m` negates every lane.
- **Choosing.** `select(mask, a, b)` takes lane `i` from `a` where the mask's lane `i` is true, and from `b` where it is false.
- **Testing.** `any` and `all` reduce a mask to one `Bool`: whether some lane is true, and whether every lane is.
- **Bits.** `mask.bits` is a `UInt64` that holds lane `i` at bit `i`, at every lane count, with the bits above the last lane 0. One type for every `N` lets generic code use it unchanged.

**A vector has at most 64 lanes, so that every mask's `bits` fit in one `UInt64`.**

### Reductions

A **reduction** combines a vector's lanes into one value. A mask has `any`, `all` and `bits` ([above](#masks)), and a vector of numbers has these:

- `sum()`, the lanes added together;
- on integer lanes, `wrappingSum()`, the lanes added with `&+`, which wraps on overflow ([Integer overflow](#integer-overflow-division-and-shifts));
- `min()` and `max()`, the least and greatest lane, through the lane type's `Comparable` witness ([Floating point](#floating-point));
- on floating-point lanes, `minNumber()` and `maxNumber()`, which skip NaN lanes as `minNumber` and `maxNumber` do.

**Every reduction combines lanes in one fixed order, the same on every target**, since a floating-point sum's rounding depends on its order and Rayo never reassociates ([Floating point](#floating-point)):

- **Halves.** A vector of `N` lanes, where `N` is a power of two from 2 up, combines its low half with its high half lane by lane: lane `i` with lane `i + N/2`, the lower lane as the left operand. That gives a vector of `N/2` lanes, which reduces the same way until one lane is left.
- **One lane.** A 1-lane vector reduces to its lane.
- **Three lanes.** A 3-lane vector reduces as `(v[0] ⊕ v[1]) ⊕ v[2]`, where `⊕` is the reduction's operation, and its padding lane is never read.

```rayo
let total = v.sum()    // for 8 lanes: ((v[0] + v[4]) + (v[2] + v[6])) + ((v[1] + v[5]) + (v[3] + v[7]))
```

**An integer sum checks each of its additions as `+` does** ([above](#integer-overflow-division-and-shifts)): it panics on overflow where overflow checks are on, and wraps where they are off. The order is fixed, so whether a sum of lanes of one width on every target, such as `Int8`, panics is the same on every target:

```rayo
let d: Simd<Int8, 4> = [100, 100, -100, -100]
let t = d.sum()        // 0: (100 + -100) + (100 + -100) never overflows, though 100 + 100 would
```

**A sum that may overflow its lane type widens the lanes first, or wraps on purpose:**

```rayo
let bytes = Simd<UInt8, 16>(loading: data, at: i)
let wide = Simd<UInt16, 16>(converting: bytes)    // exact: every UInt8 fits in a UInt16
let total = wide.sum()                            // at most 16 × 255, which fits in a UInt16
let check = bytes.wrappingSum()                   // a UInt8 checksum: wraps, never panics
```

**The order matters only to `sum()`**: to its rounding on floating-point lanes, and to whether it panics on integer lanes. Wrapping addition, `min`, `max`, `minNumber` and `maxNumber` are commutative and associative, so their reductions give the same result in any order ([Floating point](#floating-point)).

### `Vec3` and three-lane vectors

**Three-lane vectors come in two layouts**: the builtin `Simd<T, 3>` takes the room of four lanes, and `std.math`'s `Vec3` the room of three:

```rayo
struct Light(var pos: Vec3, var radius: Float)              // 16 bytes: three floats, then one
struct Light4(var pos: Simd<Float, 3>, var radius: Float)    // 32 bytes: the vector alone takes 16, aligned to 16
```

**`Simd<T, 3>` has `Simd<T, 4>`'s size and alignment, and its fourth slot is padding.** So `Simd<T, 3>` is `Pod` when `T` is, but never padding-free ([Plain data: `Pod` and bit casts](data-layout.md#plain-data-pod-and-bit-casts)).

**`Vec3` is `std.math`'s struct of three floats**, 12 bytes with no padding, written in ordinary Rayo:

```rayo
public struct Vec3(public var x: Float, public var y: Float, public var z: Float): ExpressibleByArrayLiteral, ImplicitlyCopyable {
    @inline public init(_ x: Float, _ y: Float, _ z: Float) { self.init(x: x, y: y, z: z) }

    @inline public init<let N: UInt>(arrayLiteral e: [N of Float]) {   // a literal of constants converts at compile time
        static if N == 3 { self.init(x: e[0], y: e[1], z: e[2]) }
        else { static error("a Vec3 literal needs 3 elements") }
    }

    @inline public static func + (lhs: Vec3, rhs: Vec3) -> Vec3 { Vec3(lhs.x + rhs.x, lhs.y + rhs.y, lhs.z + rhs.z) }
    ...
}
```

It offers `Simd<Float, 3>`'s operators, swizzles and reductions, so for 3D math the two differ only in layout. `shuffle` takes only `Simd` vectors. Its fields are `public`, so it is `Pod` ([Plain data: `Pod` and bit casts](data-layout.md#plain-data-pod-and-bit-casts)).
