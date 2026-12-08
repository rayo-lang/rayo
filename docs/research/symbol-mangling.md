# How languages mangle their symbols

A linker knows a function only by its symbol. When a language allows two functions the same base name, whether in different modules or as overloads, it encodes enough of each declaration into the symbol to keep them apart. The schemes below differ in what they encode, which characters they use, how a tool turns a symbol back into a name, and how they changed over time. Their own documents say what each got right and what each had to work around. Go and Zig mark the end of the range where there is no scheme at all.

| Scheme | Prefix | What a function's symbol encodes | Characters |
| --- | --- | --- | --- |
| [Itanium C++ ABI](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangling-structure) | `_Z` | Nested namespace and class path (`N…E`), parameter types, template arguments; the return type only for templates and function types | `[A-Za-z0-9_]`; `$` and `.` reserved for private implementation use |
| Rust legacy | `_ZN` | The path in Itanium's form, then a `17h` and a 16-hex-digit hash | Adds `$`, `.` and `:` ([libiberty's demangler](https://github.com/gcc-mirror/gcc/blob/master/libiberty/rust-demangle.c)) |
| [Rust v0](https://doc.rust-lang.org/rustc/symbol-mangling/v0.html) | `_R` | Crate, path, generic arguments, instantiating crate; no parameter or return types | `[A-Za-z0-9_]` |
| [Swift](https://github.com/swiftlang/swift/blob/main/docs/ABI/Mangling.rst) | `$s` | Module, type nesting, argument labels, and the function type with its result type | `[A-Za-z0-9_$]` |
| [MSVC](https://learn.microsoft.com/en-us/cpp/build/reference/decorated-names) | `?` | Name, enclosing classes and namespaces, parameter types, calling convention, return type | Adds `?`, `@` and `$` |
| [D](https://dlang.org/spec/abi.html#name_mangling) | `_D` | Qualified name, calling convention, attributes, parameters and return type | `[A-Za-z0-9_]` for D identifiers |
| Go, Zig | none | The package or module path and the name | `.` and, in Go, `/` |

## What a symbol encodes

All three of Itanium, Rust v0 and D write each identifier as its decimal length followed by its text ([Itanium's `<source-name>`](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangle.source-name), [D's `LName`](https://dlang.org/spec/abi.html#LName)). Swift does the same, and its symbol for `func f(_ x: Int, by p: inout Int)` in module `main` is `$s4main1f_2byySi_SiztF`, which `swift-demangle` prints as `main.f(_: Swift.Int, by: inout Swift.Int) -> ()`. Swift writes an unlabelled parameter as `_` in its [label list](https://github.com/swiftlang/swift/blob/main/docs/ABI/Mangling.rst), "since the number of labels should match the number of parameters".

Overloading decides whether parameters are in the symbol. C++ needs them, but encodes the return type only for templates, since ["non-template function names do not have return types encoded"](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangle.function-type). That omission came back.

GCC added the `abi_tag` attribute, which changes a symbol to tell a function apart from an earlier version with another ABI. Its manual's example is a function that "has a different return type that is not encoded in the mangled name" ([GCC manual](https://gcc.gnu.org/onlinedocs/gcc/C_002b_002b-Attributes.html)). Itanium now encodes such tags as `B <source-name>` ([ABI tags](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangle.abi-tag)). Rust has no overloading, and [RFC 2603](https://rust-lang.github.io/rfcs/2603-rust-symbol-name-mangling-v0.html#encoding-parameter-types-for-function-symbols) leaves parameter types out because crate metadata already catches mismatches and they would make symbols longer. Go and Zig have no overloading either, and they name a function by its qualified name: `fmt.Printf` or `math/rand.Int` in Go ([Go's assembler guide](https://go.dev/doc/asm#symbols)), and each declaration's fully qualified name in [Zig's LLVM backend](https://codeberg.org/ziglang/zig/src/branch/master/src/codegen/llvm.zig).

## Characters, and the tools that read them

Object files accept almost any bytes in a symbol. The problems come from the text formats around them, each of which has its own rule for which names need quoting:

- GNU `as` takes letters, digits, `_`, `.` and, on most targets, `$` unquoted ([Symbol Names](https://sourceware.org/binutils/docs/as/Symbol-Names.html)).
- A GNU ld linker script takes letters, digits, `_`, `.` and `-` unquoted ([Symbols](https://sourceware.org/binutils/docs/ld/Symbols.html)). ld.lld implements the same notation ([lld](https://lld.llvm.org/ELF/linker_script.html)). Swift's `$`, MSVC's `?` and `@`, and Go's `/` all need quotes there.
- ld64 reads `*`, `?` and `[…]` in an `-exported_symbols_list` as shell-style wildcards (`man ld`), so an MSVC name in such a list matches more than itself.
- Rust's v0 docs restrict symbols to `[A-Za-z0-9_]` because "other characters might have special meaning in some context (e.g. `.` for MSVC `DEF` files)" ([v0 Symbol Format](https://doc.rust-lang.org/rustc/symbol-mangling/v0.html)).

Go shows the cost of using its own characters. Its assembler treats `.` and `/` as punctuation, so assembly source spells them as U+00B7 `·` and U+2215 `∕` ([Go's assembler guide](https://go.dev/doc/asm#symbols)).

Unicode identifiers need an encoding of their own. Itanium ["does not yet specify a mangling for identifiers containing characters outside of `_A-Za-z0-9`"](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangle.source-name). Swift encodes such an identifier in Punycode after a `00`, using `_` as the delimiter and `A`–`J` for digits. Rust v0 follows Swift's approach, marks the identifier with a `u` and replaces Punycode's `-` with `_`.

## Compression against reading by eye

Itanium, Swift, D and Rust v0 all compress repeated parts of a symbol, and the cost is in the demangler. Itanium numbers every "substitutable component" left to right, components before the structures that contain them, and refers back with `S_`, `S0_`, … ([Compression](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangling-compression)). Builtin types and plain function names are excluded.

A demangler has to rebuild that dictionary in exactly the mangler's order, and one miscount shifts every later reference. Template parameters add another problem: in a conversion operator, a `<template-param>` "refers to some `<template-arg>`s further ahead in the mangled name" ([LLVM's Itanium demangler](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/Demangle/ItaniumDemangle.h)). Rust v0 chose byte offsets for its `B` backrefs so that "the demangler does not need to duplicate the mangler's substitution indexing logic, something that can become quite complex" ([RFC 2603, Decompression](https://rust-lang.github.io/rfcs/2603-rust-symbol-name-mangling-v0.html#decompression)). As a result, a v0 symbol can be demangled in one pass without allocating memory. Swift has both entity substitutions (`A`) and substitutions of words within identifiers.

Compression pays off when generic arguments nest. D added back references in [2.077](https://dlang.org/changelog/2.077.0.html#mangleBackref), which cut the average symbol in a Phobos unittest build by "a factor of about 3", and the longest one "from 416133 to 1142 characters".

## Growing without breaking old symbols

- **Itanium** has kept `_Z` since it began. It grew by adding productions such as ABI tags, together with a vendor suffix after `.` ([General Structure](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangling-structure)). Its return-type omission is why `abi_tag` had to exist.
- **Rust legacy** carried a hash of compiler internals, so "an alternative compiler implementation could not predict the symbol name" ([RFC 2603](https://rust-lang.github.io/rfcs/2603-rust-symbol-name-mangling-v0.html#guide-level-explanation)). Its motivation lists the other faults: generic arguments were lost, the encoding was inconsistent, and `.` "is not generally supported on all platforms". Rust's v0 replaced it with a new prefix, and rustc now calls v0 the one stable scheme, with legacy reachable only on nightly ([rustc book](https://doc.rust-lang.org/rustc/symbol-mangling/index.html)). v0 left room for a decimal version number after `_R`, which "is currently not used".
- **Swift** gave each pre-stable mangling its own prefix (`_T0` in 4.0, `$S` in 4.2, `$s` from 5), "so tools can attempt to accommodate bugs and version variations". `$s` is the stable one, because Swift's ABI has been stable on Apple platforms since Swift 5 ([swift.org](https://www.swift.org/blog/abi-stability-and-more/)).
- **MSVC**'s decorations "have changed in various versions of Visual Studio". Apart from the function and class names, a decorated name "has internal meaning only for the compiler and the linker"; `undname` turns one back into a declaration ([Decorated names](https://learn.microsoft.com/en-us/cpp/build/reference/decorated-names)).
- **D**'s 2.077 back references changed the symbol of every `extern(D)` entity whose mangling repeats an identifier or type.

## Prefixes the demanglers claim

`llvm::demangle` tries Itanium (one to four `_` before a `Z`), then `_R`, then `_D`, and then removes one leading `_` (as Mach-O adds) and tries again. Microsoft's `?` scheme comes last ([Demangle.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Demangle/Demangle.cpp)). binutils' `cplus_demangle` recognises Rust's `_R` and `_ZN…17h…E`, then Itanium's `_Z` and `_GLOBAL_`, then `_D`. Ada's `_ada_` and Java's names are handled only when asked for by style ([cplus-dem.c](https://github.com/gcc-mirror/gcc/blob/master/libiberty/cplus-dem.c), [rust-demangle.c](https://github.com/gcc-mirror/gcc/blob/master/libiberty/rust-demangle.c)). Swift's own demangler claims `_T0`, `$S`, `$s`, `$e` (Embedded Swift), each optionally after `_`, and `@__swiftmacro_` ([Demangler.cpp](https://github.com/swiftlang/swift/blob/main/lib/Demangling/Demangler.cpp)). **None of them claims `_Y`.** `llvm-cxxfilt` 23.1 and Xcode's `swift-demangle` both leave `_Y4mainF1f0i2byRN4main4PairEE`, and its Mach-O form `__Y4main…`, unchanged.

## Implication for Rayo

Rayo's scheme takes Rust v0's character set and readability, Itanium's and D's identifier encoding, and Swift's labels. It leaves out the parts that cost the others most. For example, `main.f(_: Int, by: &Pair)` is `_Y4mainF1f0i2byRN4main4PairEE`.

- **Prefix `_Y`.** C reserves identifiers that begin with an underscore and a capital letter ([C11 §7.1.3](https://www.open-std.org/jtc1/sc22/wg14/www/docs/n1570.pdf)), so conforming C code never defines one. No demangler above claims `_Y`, so none would misread a Rayo symbol as its own.
- **Only `[A-Za-z0-9_]`.** This is v0's rule, for v0's reason: every text format above takes such a name unquoted. That covers assembler source, GNU ld and ld.lld linker scripts, ld64 export lists, and the DEF files that lld-link and link.exe read. Rayo identifiers are already in that set, so Rayo needs no Punycode yet. If it ever allows Unicode identifiers, Swift's and v0's encoding is the precedent to follow.
- **Length-prefixed identifiers, `0` for no label.** Itanium, D, Swift and v0 all use the decimal-length form, and none of them needs an escape character. An empty identifier marks a parameter without a label, as Swift's `_` placeholder does. It keeps labels and parameters one-to-one, so `f(ab: Int, _: Int)` and `f(a: Int, b: Int)` stay distinct.
- **Module, type scopes, member tag, labelled parameters, `E`.** Rayo overloads on labels, types and borrows (`R`, `W`), so they all go in, as Swift's labels and Itanium's parameters do. `N<module><id>E` has Itanium's terminator, which leaves room for nested types and generic arguments.
- **No result type.** Rayo doesn't overload on it, as C++ doesn't for plain functions. The `abi_tag` episode shows the cost of leaving it out: a later change to a result type alone keeps the symbol. That is acceptable while Rayo makes no promise across versions.
- **No substitutions, backrefs or hash.** Without generics, symbols stay short, and anyone can read them by eye. Itanium's dictionary is the hardest part of its demangler, and legacy Rust's hash is what made its symbols unpredictable. If generics later make symbols long, D's numbers show what compression buys. v0's byte-offset backrefs would be the precedent to follow, since they keep the demangler single-pass. They would come under a new tag, so symbols without one keep their form.
- **No stability promise yet, but additive growth.** Swift and v0 both reserved room to change (new prefixes; an unused version number). Rayo instead gives each later addition a new tag, so a symbol the scheme gives today stays the same. A promise like Swift's can wait until separately compiled libraries need one.
- **The compiler demangles.** Like `undname` or `swift-demangle`, Rayo's demangler turns a symbol back into the function's qualified name, such as `main.f(_: Int)`. Because the scheme has no substitutions, it does so in one pass.
