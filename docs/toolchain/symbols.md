# Symbols

How `rayoc` names each function in the object code it writes: the scheme its mangled symbols follow, what a symbol encodes, and how the scheme grows with the language. [TOOLCHAIN.md](../../TOOLCHAIN.md) says how to build and run the toolchain itself.

Every Rayo function is emitted under a mangled symbol, in a scheme of Rayo's own, so that two functions the language tells apart are two symbols. Two modules' functions of one name differ, and so do overloads of one name, a struct's static function and its method of one name, and two structs' members of one name. The symbol spells the function's qualified name, as the Rayo IR's text shows it, and the compiler reads each symbol back into it.

A static function's qualified name is its struct's name, a `.` and its own, as `main.Enemy.boss(hp: Int)`. A method's also shows its receiver first, as `main.Enemy.takeHit(self: mutable &Enemy, _: Int)`.

When a static function's first argument has the label `self`, the compiler prints `static` before its qualified name. This distinguishes `static main.Pair.make(self: &Pair)` from the method `main.Pair.make(self: &Pair)`. The symbol encodes that distinction with `S` and `M`.

A member that an extension adds to another module's type has the type's module before the type, after its own, as `main.std.Int.doubled(self: &Int)`. So two modules that add the same member to one type declare two functions, each with a name and a symbol of its own. A member that the type's own module declares has the same name and symbol whether the type's body or an extension holds it.

An initializer's qualified name is its type's, a `.` and `init`, as `main.Fraction.init(whole: Int)`. A function that a program calls `` `init` `` keeps its backticks there, as `` main.Fraction.`init`(whole: Int) ``, and the symbol tells the two apart with `I` and `S` or `M`.

A type has one `deinit` at most, so its qualified name is the type's and `deinit`, with no parameters, as `main.Torch.deinit`. Each type with something to destroy also has a function that destroys a value of it, which the compiler writes: it runs the type's `deinit` and then destroys its parts, and every destruction of a whole value calls it. Its qualified name ends in `destroy`, as `main.Torch.destroy`. An array is std's type, so the function for a `[2 of Torch]` is `std.[2 of Torch].destroy`.

What other languages' schemes teach, and what this one takes from them, is in [symbol-mangling.md](../research/symbol-mangling.md).

Three kinds of symbol keep names of their own. A C function that a program declares with `extern(c)` is emitted under its C name. The runtime's functions keep the names its LLVM IR gives them, such as `rayo.panic`. The program's `main` takes the runtime's name `rayo.main` as a second name, through an LLVM alias, which is the name the runtime's C entry point calls it by.

```ebnf
symbol     = ".Y" owner name parameter* "E"
           | ".Y" type extender? "I" parameter* "E" (* an initializer of a type, which has no name *)
           | ".Y" type destroyer ;
owner      = module "F"                            (* a module's own function *)
           | type extender? member ;               (* a function that is a member of a type, after the type *)
extender   = "E" module ;                          (* the module that adds the member, where it isn't the type's *)
member     = "S"                                   (* a static function *)
           | "M" ;                                 (* a method, whose receiver is its first parameter *)
destroyer  = "D"                                   (* the type's deinit *)
           | "X" ;                                 (* the function that destroys a value of the type *)
module     = word                                  (* main, std *)
           | backref ;
name       = word ;                                (* the function's name, before its parameters *)
parameter  = label reference? type ;
label      = word | "0" ;                          (* 0 where the parameter has no label *)
reference  = "R"                                   (* &T *)
           | "W" ;                                 (* mutable &T *)
type       = "N" module word generics? "E"         (* a type, by its module, its name and its generic arguments *)
           | backref ;
generics   = "I" argument+ "E" ;
argument   = type
           | "K" number "_" ;                      (* a value, such as an array's count *)
backref    = "B" index ;                           (* the module or type the symbol spells at that offset *)
index      = "_" | base62 "_" ;                    (* _ for 0, and any other offset less one *)
base62     = (digit | letter)+ ;                   (* 0-9, then a-z, then A-Z *)
word       = number text ;                         (* 4main: the text's length, then the text *)
text       = (letter | "_") (letter | digit | "_")* ;
number     = "0" | nonzero-digit digit* ;
```

So `main.f(_: Int, by: &Pair)` is `.Y4mainF1f0N3std3IntE2byRNB_4PairEE`, `std.print(_: Bool)` is `.Y3stdF5print0NB_4BoolEE`, and `main.swap(_: mutable &Pair, _: mutable &Pair)` is `.Y4mainF4swap0WNB_4PairE0WBc_E`. The static function `main.Rect.union(_: &Rect, _: &Rect)` is `.YN4main4RectES5union0RB_0RB_E`, and the method `main.Enemy.takeHit(self: mutable &Enemy, _: Int)` is `.YN4main5EnemyEM7takeHit4selfWB_0N3std3IntEE`. The initializer `main.Fraction.init(whole: Int)` is `.YN4main8FractionEI5wholeN3std3IntEE`. The method `main.std.Int.doubled(self: &Int)`, which `main` adds to std's `Int`, is `.YN3std3IntEE4mainM7doubled4selfRB_E`. The `deinit` `main.Torch.deinit` is `.YN4main5TorchED`, `main.Torch.destroy` is `.YN4main5TorchEX`, and `std.[2 of Torch].destroy` is `.YN3std5ArrayIN4main5TorchEK2_EEX`.

- **The prefix `.Y`** starts with a `.`, which no identifier holds in Rayo, C, C++, Rust, Swift, Go or Zig. So no function a program declares by its name, an `extern(c)` one included, and no C function a library defines, ever takes a Rayo function's symbol. No other language's demangler claims the prefix.
- **After the prefix, a symbol holds only letters, digits and `_`**. A Rayo identifier holds only those characters, and never starts with a digit, so its length tells where it ends. GNU `as`, GNU ld's and ld.lld's linker scripts and ld64's export lists take such a symbol unquoted, as do the linkers themselves. Only a DEF file for `link.exe` or `lld-link` gives a `.` a meaning, so one written by hand quotes the symbol.
- **What a symbol encodes** is what tells functions apart: the module, the type the function is a member of, its name, and each parameter's label, reference and type. The result type is left out, since no two functions of one module differ only in it.
- **Every type is spelled one way**, by the module that declares it, its name and its generic arguments. The program's `Pair` is a type of `main`, and a struct that std declares is std's, whichever module's function names it. `Int` is std's type of that name, `[3 of Int]` is std's `Array<Int, 3>`, whose arguments are the type `Int` and the value `K3_`, and `*Int` is std's `Pointer<Int>`. So no type has a spelling of its own, and none changes when std declares it in Rayo.
- **A module or a type that the symbol spelled already is a back-reference**, `B` and the offset in bytes, counted from just after `.Y`, where it was first spelled. The offset always points before the `B`, at the production its place reads, so the compiler reads a symbol without a table, and a wrong offset spoils only its own reference. A reading through a back-reference stops at its `B`, so no back-reference leads back to itself.

**A later construct takes a production of its own, whose spelling the scheme fixes now**, so that it changes no symbol that holds none of it:

- **A nested type** spells each enclosing type's name inside `N…E`, outermost first.
- **A parameter whose type is one of the declaration's generic parameters** spells it as `G` and the parameter's index, written as a back-reference's is, so two functions that one instance would make alike stay two symbols.

A new type of any kind, an enum or one of std's, is named by its module and its name, as every type is, so it needs no production of its own.

The scheme promises nothing across versions of `rayoc`: every function of a program is compiled together, so no symbol of one version needs to match another's. It will once separately compiled libraries need it to.
