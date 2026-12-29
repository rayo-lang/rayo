# Lexical

[12 · Grammar](../12-grammar.md)

The lexical grammar determines which tokens the parser receives. It covers names, literals, operators and the punctuation that separates or groups them.

```ebnf
identifier   = (letter | '_') (letter | digit | '_')* | '`' any-keyword '`'
             | '$' digits                                     (* implicit closure parameters: $0, $1 *)
             | '\(' expression ')' ;                          (* computed name, from a const string (09) *)
int-literal  = digits | '0x' hexdigits | '0b' bindigits | '0o' octdigits ;
float-literal= digits '.' digits exponent? | digits exponent ;
exponent     = ('e' | 'E') ('+' | '-')? digits ;
string-lit   = '"' (char | escape | '\(' expression ')')* '"'
             | '"""' newline (char | newline | escape | '\(' expression ')')* newline (' ' | '\t')* '"""' ;
plain-string-lit = '"' (char | escape)* '"' ;                     (* no interpolation: an import's header names and its prefix (08) *)
escape       = '\' ('0' | 'n' | 'r' | 't' | '\' | '"' | "'" | 'u{' hexdigits '}') ;
comment      = '//' to-end-of-line | '/*' nested-comment '*/' ;
```

**A source file is UTF-8, and one that isn't is a compile error.**

**A byte order mark, U+FEFF, may start a source file, and is ignored there.** Some editors write one at the start of each file they save. It says nothing about the program, so the file means what it would without it, and the character after it is the first of line 1. Anywhere else outside a comment or a string, a byte order mark is a compile error, as is any other character that no token starts with, such as a no-break space.

**A `\u{…}` escape stands for the UTF-8 encoding of the Unicode scalar value it names**, since a string is UTF-8 bytes ([04](../04-types/collections.md#strings)). It holds one to eight hex digits, naming a value from 0 to D7FF or from E000 to 10FFFF. Any other value is a compile error.

**One or more `_` may stand between two digits of a number literal**, and add nothing to its value, so `1_000` is `1000`. A `_` anywhere else in a literal, as in `1_`, `1_.5`, `1e_3` or `0x_1`, is a compile error.

**A `-` is always an operator.** 04 says when a prefix one is checked with its literal as one value, so that `-128` fits an `Int8` ([04](../04-types/collections.md#literals)).

**`any-keyword` is any keyword or contextual keyword below**, so either kind, written in backticks, is an identifier. Its name is the word without the backticks, so a program can declare a C function that C calls `alloc`:

```rayo
extern(c) func `alloc`(_ size: UInt) -> *UInt8
```

Backticks around anything else are a compile error, and so is a backtick that no other closes on its line.

**A keyword in backticks is never the keyword.** Inside a method, `` `self` `` is a parameter or a local of that name, not the receiver. After a `.`, `init`, `deinit` and `self` have a meaning of their own, and so does `alloc` after a value or a type ([Notes](notes.md#operators-and-punctuation)), so a member with one of those names takes the backticks there too. Any other keyword names the member with them or without:

```rayo
enum Slot {
    case `nil`, full(Item)
    static func `init`() -> Slot { .nil }     // .nil and .`nil` are the same case
}
let slot = Slot.`init`()                      // the static function; Slot.init would name an initializer
```

**A multi-line string holds the lines between its delimiters**, each with the closing `"""` line's indentation removed, and joined by `\n`. The newlines after the opening `"""` and before the closing one aren't part of it:

```rayo
let banner = """
    Wave 3
      Boss incoming
    """                         // "Wave 3\n  Boss incoming"
```

**After `.` in a member access, an integer literal ends before the next `.`**, so `t.0.1` is two element accesses, not one with the float literal `0.1`.

**The keywords are these:** `let var ref const func task struct enum protocol extension typealias import public private
init deinit self Self if else guard when case for in while repeat break continue return
throw try catch do defer static mutable consuming copy consume borrow mutating any some
where with await unsafe unchecked alloc extern as is nil true false
associatedtype subscript`.

**Contextual keywords are keywords only in the positions below, and can be used as identifiers anywhere else.** They are `mutate`, `get`, `set`, `move`, `of`, `error`, `prefix`, `union`, `borrows` and `outlives`. Some of those positions are narrow:

- **`union`** is a keyword only after a declaration's attributes and modifiers, or at the start of an import config rule, when an identifier follows it, so `a.union(b)` stays a method call;
- **`error`** only after `static`;
- **`prefix`** only in an `import(c) … where` clause;
- **`borrows`** and **`outlives`** only in a `where` clause, right after an item's subject. A requirement starts with a type, and a dotted path such as `out.items` parses as a type too, so the token after it tells a `borrows-item` from a constraint.

**Argument labels may be keywords.** A parameter's argument label ([01](../01-values-and-ownership/parameters.md#argument-labels)), and the label a call writes before an argument, can be any keyword:

```rayo
func index<T: Equatable>(of x: &T, in s: &[T]) -> UInt?    // 'of' and 'in' as the parameters' labels
let i = index(of: h, in: handles)                           // and before the arguments
```

**A label named `self` leaves the method's receiver unchanged.** Inside a method, `self` refers to the receiver and the parameter's local name refers to the argument.

```rayo
struct Point(let x: Int) {
    func distance(self other: &Point) -> Int { self.x - other.x }
}
let a = Point(x: 7)
let b = Point(x: 3)
let delta = a.distance(self: b)      // self is a, other is b
```

**A keyword label is never ambiguous.** A label before an argument is always followed by `:`, and a label in a parameter by the parameter's name and then `:`, with the type after the `:`.

**A trailing closure's label is an identifier, never a keyword**, so a keyword after a closure's `}`, such as `else` or `catch`, always reads as that keyword. A parameter whose argument label is a keyword takes its closure inside the parentheses.
