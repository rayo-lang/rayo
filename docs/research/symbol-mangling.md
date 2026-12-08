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

`llvm::demangle` tries Itanium (one to four `_` before a `Z`), then `_R`, then `_D`, and then removes one leading `_` (as Mach-O adds) and tries again. Microsoft's `?` scheme comes last ([Demangle.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Demangle/Demangle.cpp)). binutils' `cplus_demangle` recognises Rust's `_R` and `_ZN…17h…E`, then Itanium's `_Z` and `_GLOBAL_`, then `_D`. Ada's `_ada_` and Java's names are handled only when asked for by style ([cplus-dem.c](https://github.com/gcc-mirror/gcc/blob/master/libiberty/cplus-dem.c), [rust-demangle.c](https://github.com/gcc-mirror/gcc/blob/master/libiberty/rust-demangle.c)). Swift's own demangler claims `_T0`, `$S`, `$s`, `$e` (Embedded Swift), each optionally after `_`, and `@__swiftmacro_` ([Demangler.cpp](https://github.com/swiftlang/swift/blob/main/lib/Demangling/Demangler.cpp)). **None of them claims `_Y` or `.Y`.** `llvm-cxxfilt` 23.1 and Xcode's `swift-demangle` both leave `.Y4mainF1f0i2byRNB_4PairEE`, and its Mach-O form `_.Y4main…`, unchanged.

## Implication for Rayo

Rayo's scheme takes Rust v0's character set and back-references, Itanium's and D's identifier encoding, and Swift's labels. It leaves out the parts that cost the others most. For example, `main.f(_: Int, by: &Pair)` is `.Y4mainF1f0i2byRNB_4PairEE`.

- **Prefix `.Y`.** Itanium's `_Z` and v0's `_R` rest on C reserving names that begin with an underscore and a capital letter ([C11 §7.1.3](https://www.open-std.org/jtc1/sc22/wg14/www/docs/n1570.pdf)), which leaves such a name valid in C all the same. A `.` is valid in no identifier of C, C++, Rust, Swift, Go or Zig, so no name a program declares can be a Rayo symbol. Swift's `$` falls short of that, since GCC and Clang accept `$` in C identifiers. No demangler above claims `.Y`, so none would misread a Rayo symbol as its own.
- **After the prefix, only `[A-Za-z0-9_]`.** This is v0's rule, for v0's reason: every text format above takes such a name unquoted. Of the formats above, GNU `as`, the linker scripts and ld64's export lists take the prefix's `.` unquoted. Only a DEF file gives a `.` a meaning, so one written by hand quotes the symbol. Today none is, since every Rayo function's symbol is internal to its object file. Rayo identifiers are already in that set, so Rayo needs no Punycode yet. If it ever allows Unicode identifiers, Swift's and v0's encoding is the precedent to follow.
- **Length-prefixed identifiers, `0` for no label.** Itanium, D, Swift and v0 all use the decimal-length form, and none of them needs an escape character. An empty identifier marks a parameter without a label, as Swift's `_` placeholder does. It keeps labels and parameters one-to-one, so `f(ab: Int, _: Int)` and `f(a: Int, b: Int)` stay distinct.
- **Owner, member tag, labelled parameters, `E`.** Rayo overloads on labels, types and borrows (`R`, `W`), so they all go in, as Swift's labels and Itanium's parameters do. `N<module><id>E` has Itanium's terminator, which leaves room for nested types and generic arguments.
- **No result type.** Rayo doesn't overload on it, as C++ doesn't for plain functions. The `abi_tag` episode shows the cost of leaving it out: a later change to a result type alone keeps the symbol. That is acceptable while Rayo makes no promise across versions.
- **Back-references by byte offset, one spelling for every type, and no hash.** Rayo takes v0's back-references and references to generic parameters, for the reasons the [Compression](#compression) section measures. It spells every type one way, by the module that declares it and its name, and abbreviates neither std nor any type, for the reason that section's last paragraph gives. Legacy Rust's hash is what made its symbols unpredictable, so Rayo has none.
- **No stability promise yet.** Swift and v0 both reserved room to change (new prefixes; an unused version number). Rayo fixes now the spellings of what later versions add, generic arguments and std's types among them, so their arrival changes no symbol that holds none of them. A promise like Swift's can wait until separately compiled libraries need one.
- **The compiler demangles.** Like `undname` or `swift-demangle`, Rayo's demangler turns a symbol back into the function's qualified name, such as `main.f(_: Int)`. Its back-references point at offsets, so it reads in one pass and keeps no table.

## Compression

Generics make a symbol repeat itself. A method of `std.List<std.Optional<main.Enemy>>` that takes an element spells `std.Optional<main.Enemy>` twice, and `std` and `main` inside each. The schemes above compress such repeats in five ways, which differ in what a demangler must keep and redo. This section sets out each from its own documents, then measures the ones that fit Rayo's grammar.

### How each scheme compresses

- **Itanium** numbers its substitution candidates and refers back with `S_`, `S0_`, `S1_` and so on. The number is "a sequence number in base 36, using digits and upper case letters" ([seq-id](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangle.seq-id)). Candidates are prefixes of qualified names, template parameters, and types other than builtins. A function's own name is not one ([Compression](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangling-compression)).
- **Itanium's standard abbreviations** stand for `std` itself (`St`), `std::allocator` (`Sa`), `std::basic_string` (`Sb`), and the `char` forms of `std::string` and the streams (`Ss`, `Si`, `So`, `Sd`) ([Compression](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangling-compression)).
- **Itanium's template parameter references** `T_`, `T0_`, … name a function template's parameter by its index, in the template's own signature ([template-param](https://itanium-cxx-abi.github.io/cxx-abi/abi.html#mangle.template-param)). A member of a class template is written with its arguments instead.
- **Swift** numbers modules, nominal types and protocols as Itanium numbers its candidates, and refers back with `A` and an index ([Mangling.rst](https://github.com/swiftlang/swift/blob/main/docs/ABI/Mangling.rst)). Its standard types take `S` and a letter, as `Si` for `Int`, `SS` for `String` and `Sq` for `Optional`. Later ones go under a second level, `Sc`.
- **Swift's word substitutions** work inside identifiers. An identifier whose length starts with `0` refers to earlier words by letter, `a` to `z`, the last in upper case ([Mangling.rst](https://github.com/swiftlang/swift/blob/main/docs/ABI/Mangling.rst)). A word ends at `_` or where a lower-case letter meets an upper-case one, and only words of two characters or more are kept ([ManglingUtils.h](https://github.com/swiftlang/swift/blob/main/include/swift/Demangling/ManglingUtils.h)).
- **Rust v0** writes `B` and the "0-based offset in bytes starting from just after the `_R` prefix", which "always refer to a position before the backref itself" ([Backref](https://doc.rust-lang.org/rustc/symbol-mangling/v0.html#backref)). It works because every production it can point to ends unambiguously. Paths, their prefixes, and types other than basic ones can be pointed to ([RFC 2603](https://rust-lang.github.io/rfcs/2603-rust-symbol-name-mangling-v0.html#compression)).
- **D** writes `Q` and a base-26 number, in upper case but for its last digit, for any identifier or non-basic type spelled before ([Back references](https://dlang.org/spec/abi.html#back_ref)). The druntime demangler subtracts the number from the `Q`'s own position ([core/demangle.d](https://github.com/dlang/dmd/blob/master/druntime/src/core/demangle.d)). An identifier's target starts with a digit, a type's with a letter.
- **MSVC** writes a digit, `0` to `9`, for one of the first ten names, and in a separate table for one of the first ten parameter types longer than one character ([MicrosoftMangle.cpp](https://github.com/llvm/llvm-project/blob/main/clang/lib/AST/MicrosoftMangle.cpp)). Later repeats are spelled out in full.
- **A hash** bounds a symbol's length and gives up what it hashes. MSVC hashes a decorated name longer than its limit of 4096 characters ([C4503](https://learn.microsoft.com/en-us/cpp/error-messages/compiler-warnings/compiler-warning-level-1-c4503)). Clang writes such a name as `??@`, an MD5 in hex, and `@` ([MicrosoftMangle.cpp](https://github.com/llvm/llvm-project/blob/main/clang/lib/AST/MicrosoftMangle.cpp)). LLVM's demangler returns such a name unchanged: "We can't demangle it" ([MicrosoftDemangle.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Demangle/MicrosoftDemangle.cpp)). Rust legacy's `17h` suffix hashes the path, the type and the generic arguments ([legacy.rs](https://github.com/rust-lang/rust/blob/master/compiler/rustc_symbol_mangling/src/legacy.rs)).
- **A table outside the symbol** compresses the object file's string table instead. A 2015 swift-dev post found that "almost half of the size of libswiftCore.dylib" was string tables, and a dictionary cut five dylibs' tables by about 31% ([swift-dev](https://lists.swift.org/pipermail/swift-dev/Week-of-Mon-20151214/000479.html)). RFC 2603 turned down a trained zstd dictionary because it "loses all human-readability" ([Rationale](https://rust-lang.github.io/rfcs/2603-rust-symbol-name-mangling-v0.html#rationale-and-alternatives)).

Few of these sources measure what compression buys. D's 2.077 cut the average Phobos unittest symbol by a factor of about 3 ([changelog](https://dlang.org/changelog/2.077.0.html#mangleBackref)). Itanium's ABI, Swift's mangling document, RFC 2603 and Microsoft's documents give no numbers, so the measurements below are this note's own.

### What each costs

| Method | What the demangler keeps | What one wrong reference spoils | A later construct | Fit to Rayo's grammar |
| --- | --- | --- | --- | --- |
| Numbered substitutions (Itanium, Swift's `A`) | A table, rebuilt in the mangler's exact order | Every later reference | Must say whether and where it enters the table | `S` is already the static tag's letter |
| Words inside identifiers (Swift) | Up to 26 words, split as the mangler splits them | Every later word reference | Unaffected | Its `0` is Rayo's empty label |
| Standard abbreviations | A fixed table | That type only | A new entry changes the symbols that spelled the type | `S` and a letter, as Itanium and Swift do |
| Byte offsets (Rust v0) | Nothing: the demangler reads the expected production at the offset | One reference | Is a target as soon as it exists | Rayo's productions end in `E` or at a known length |
| Relative offsets (D) | Nothing, as for v0 | One reference | Is a target as soon as it exists | Words start with digits and types with letters, as in D |
| Ten slots (MSVC) | Two tables of ten | Every later reference of that table | Competes for the ten slots | Digits start Rayo's words, and MSVC needs `?`, `@` and `$` |
| A hash | Nothing it can read back | Nothing, since nothing in it reads back | Unaffected | Loses what `rayoc`'s demangler reads back |

**Numbered substitutions are where the bugs are.** GCC's ABI version 8 "corrects the substitution behavior of function types with function-cv-qualifiers" ([GCC](https://gcc.gnu.org/onlinedocs/gcc/C_002b_002b-Dialect-Options.html)). LLVM's Itanium demangler adds to its table at nine places, each of which must match the mangler ([ItaniumDemangle.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/Demangle/ItaniumDemangle.h)). Swift guards its own order by demangling and remangling each symbol in debug builds, and aborting where the two differ ([Mangler.cpp](https://github.com/swiftlang/swift/blob/main/lib/Basic/Mangler.cpp)).

**Offsets need only a bound.** LLVM's v0 demangler rejects a backref that isn't before itself and stops at 500 levels of recursion ([RustDemangle.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/Demangle/RustDemangle.cpp)). The druntime one refuses a "recursive back reference". As a rough measure of the whole demangler, LLVM's runs to 6,271 lines for Itanium, 2,569 for MSVC, 1,259 for v0 and 723 for D.

**Every method above writes its references in `[A-Za-z0-9_]`.** Only the names around them differ: Swift's prefix has a `$`, and MSVC's names need `?`, `@` and `$`.

**Tools and limits ask little of Rayo.** No debugger, profiler or `nm` demangles `.Y`, so a reader sees the raw symbol or `rayoc`'s demangler's output either way. A back-reference makes the raw symbol harder to read by eye, and an abbreviation less so. ELF and Mach-O name a symbol by a 32-bit offset into a string table, and COFF moves any name over 8 bytes there ([ELF.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/BinaryFormat/ELF.h), [MachO.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/BinaryFormat/MachO.h), [COFF.h](https://github.com/llvm/llvm-project/blob/main/llvm/include/llvm/BinaryFormat/COFF.h)). CodeView caps a record at 0xFF00 bytes, and LLVM truncates names to fit ([CodeViewDebug.cpp](https://github.com/llvm/llvm-project/blob/main/llvm/lib/CodeGen/AsmPrinter/CodeViewDebug.cpp)). The longest uncompressed symbol below has 212 characters, so for Rayo compression is about size and reading.

### Measurements

A throwaway script encodes 34 Rayo functions under each method that fits Rayo's grammar, decodes each symbol back, and checks that it reads back as the function it came from. Twelve are of the kinds `rayoc` gives symbols to through v0.6. They include overloads with four struct parameters, static functions, methods, and a method of a nested type. The other 22 are generic, as v0.13 and std will bring:

- methods of `List`, `Optional`, `Box` and `Result` with nested arguments, such as `std.List<std.Optional<main.Enemy>>.append(_: std.Optional<main.Enemy>)`;
- generic functions, such as `std.swap<main.Enemy>(_: mutable &main.Enemy, _: mutable &main.Enemy)`;
- functions that take generic types, such as `main.merge(_: &List<Optional<Enemy>>, _: &List<Optional<Enemy>>, into: mutable &List<Optional<Enemy>>)`.

Each scheme is cast in Rayo's grammar: a back-reference or substitution takes a letter, and generic arguments go between `I` and `E`. A reference is written only where it is shorter than the spelling it stands for, except Itanium's, which its ABI requires. The rows marked "params" write a parameter's declared type, with `G_`, `G0_`, … for the declaration's generic parameters. Those marked "path" spell a member's enclosing type as a parameter's type is spelled, so a later type can refer back to it. The others spell each enclosing type's name alone, with a tag before each, as `T5Enemy`.

| Method | Total | Of none | Non-generic 12 | Generic 22 | Longest | Non-generic changed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| None | 2618 | 1.00 | 577 | 2041 | 212 | 0 |
| Itanium numbered | 1856 | 0.71 | 463 | 1393 | 107 | 7 |
| Rust v0 byte offsets | 1923 | 0.73 | 476 | 1447 | 111 | 7 |
| D relative offsets | 1887 | 0.72 | 471 | 1416 | 111 | 7 |
| Swift words | 2265 | 0.87 | 513 | 1752 | 170 | 7 |
| std abbreviations | 2031 | 0.78 | 573 | 1458 | 128 | 2 |
| Generic parameter references | 2199 | 0.84 | 577 | 1622 | 154 | 0 |
| Params, abbreviations | 1772 | 0.68 | 573 | 1199 | 106 | 2 |
| Itanium, params, path, abbreviations | 1450 | 0.55 | 463 | 987 | 72 | 11 |
| D, params, path, abbreviations | 1462 | 0.56 | 467 | 995 | 75 | 11 |
| v0, params, path, abbreviations | 1482 | 0.57 | 471 | 1011 | 72 | 11 |

Three things stand out:

- **The three reference schemes come within 4% of each other.** Alone, Itanium's is shortest because it also refers back to prefixes of paths, which Rayo's flat `N…E` doesn't offer v0 and D.
- **std's types are much of what generic symbols repeat.** Abbreviating six of them saves 583 characters on the generic symbols, close to the 594 that v0's references save alone.
- **Swift's words gain least**, because Rayo's symbols repeat whole identifiers and types far more than parts of identifiers.

### Recommendation

Rayo should take Rust v0's byte-offset back-references, together with std abbreviations, references to generic parameters, and a member's type spelled as a type. On the sample, that halves the generic symbols' total (2041 to 1011 characters) and cuts the longest from 212 to 72.

**Back-references by byte offset, as v0's.** The demangler keeps no table and reads in one pass, and a wrong offset spoils one reference. Itanium's numbering came out 2% shorter, at the cost of a table that mangler and demangler must build in the same order. D's offsets came out 1.4% shorter, but give each reference to one target a different spelling, as `Qr`, `QBm` and `QCd` for `main` in one symbol. With v0's, every reference to one target in a symbol reads the same, as `B_` does for the module a free function starts with.

**Abbreviations for std's types**, as Itanium's and Swift's, save nearly as much as the references, for a fixed table.

**References to generic parameters** write a parameter's declared type. That is shorter, and it keeps apart two methods that one instance would otherwise give one symbol, such as `List<T>.append(_: T)` and `List<T>.append(_: Int)` where `T` is `Int`.

**A member's type spelled as a type** lets a parameter of that type refer back to it, as `Rect.union(_: &Rect, _: &Rect)` does. It also gives a member of any type, a scalar included, one form.

```ebnf
symbol     = ".Y" owner name generics? parameter* "E" ;
owner      = module "F"                            (* a module's own function *)
           | type member ;                         (* a function in a type's body, after the type *)
member     = "S"                                   (* a static function *)
           | "M" ;                                 (* a method *)
module     = word | "St" | backref ;               (* St: std *)
generics   = "I" type+ "E" ;                       (* a type's or a generic function's arguments *)
type       = scalar
           | "A" number "_" type                   (* [number of T] *)
           | "P" type                              (* *T *)
           | "N" module (word generics?)+ "E"      (* a named type: its module, then each name of its path *)
           | "S" std-type generics?                (* one of std's types *)
           | "G" index                             (* the declaration's generic parameter of that index *)
           | backref ;
std-type   = "b" | "l" | "q"                       (* Box, List, Optional *)
           | "r" | "s" | "x" ;                     (* Result, String, Text *)
backref    = "B" index ;                           (* the module or type spelled at that offset *)
index      = "_" | base-62 "_" ;                   (* 0 as _, and n as n - 1 in base 62 *)
base-62    = (digit | letter)+ ;                   (* 0-9, then a-z, then A-Z *)
```

`parameter`, `label`, `reference`, `scalar`, `word`, `text` and `number` stay as they are. Three rules go with the productions:

- **An offset counts bytes from just after `.Y`**, so the `_` that Mach-O adds in front moves no offset.
- **A module or type the symbol has spelled before is a back-reference to its first spelling**, unless it is `St`, a scalar, a `G` or one of std's types without arguments, which no reference makes shorter. On the sample, this rule costs one character more than writing a reference only where it is shorter.
- **Generic parameters are numbered across the declaration**: each enclosing type's, outermost first, then the function's own. A parameter's type is its declared type, and every `generics` holds the instance's arguments.

So `std.List<std.Optional<main.Enemy>>.append(_: std.Optional<main.Enemy>)` is `.YSlISqIN4main5EnemyEEEM6append0G_E`, 35 characters in place of 84. `main.static Rect.union(_: &Rect, _: &Rect)` is `.YN4main4RectES5union0RB_0RB_E`, and `main.f(_: Int, by: &Pair)` is `.Y4mainF1f0i2byRNB_4PairEE`.

**Compression changes most non-generic symbols too**: eleven of the sample's twelve differ from their uncompressed form. A member's `4mainT5Enemy` becomes `N4main5EnemyE`, a repeated `4main` becomes `B_`, and `3std` becomes `St`. Nothing depends on the uncompressed spelling, since the scheme promises nothing across versions.

**A later construct extends the grammar without touching these productions.** An enum is a named type, as a struct is, and a nested type adds names inside `N…E`. A new kind of type, such as a tuple or a function type, takes a letter of its own and is a target of `B` as soon as it exists. A new kind of member, such as an initializer or a subscript, takes a tag. A std type that later earns an abbreviation takes a free letter, or a second level as Swift's `Sc` does, and changes only the symbols that spell it.

**The demangler reads in one pass and keeps only the generic arguments.** On `B` it reads the offset and refuses one that isn't before the `B`. It then reads a module or a type at that offset, as the position calls for, and returns. It bounds its depth, as LLVM's v0 demangler does, so a malformed symbol can't loop. It looks up `S` and a letter in a fixed table, and replaces each `G` with the instance's argument of that index, refusing an index past them. As Swift's mangler does, `rayoc`'s tests demangle each symbol and compare it with the function it came from.

**What Rayo took.** Rayo takes the back-references, the references to generic parameters and a member's type spelled as a type, and leaves out the abbreviations, `St` and the scalars' letters among them. A scalar, an array and a pointer are types std will declare once it is written in Rayo, as `Int`, `Array<T, N>` and `Pointer<T>`. Spelled as those types from the start, by their module and their name, their symbols don't change when std declares them, and no type has a spelling of its own. The cost is length: `std.List<std.Optional<main.Enemy>>.append(_: …)` is `.YN3std4ListINB0_8OptionalIN4main5EnemyEEEEEM6append0G_E`, 56 characters, where the recommendation gives 35 and the uncompressed scheme 84.
