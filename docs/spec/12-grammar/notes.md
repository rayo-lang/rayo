# Notes

[12 · Grammar](../12-grammar.md)

## Blocks and closure literals

**A closure literal is never a statement.** A `{` at the start of a statement begins a closure literal, and one used as a whole statement is a compile error, since it would never run. `do { … }` groups statements instead:

```rayo
{ reset() }         // error: this closure would never run
do { reset() }      // groups statements, and runs them
```

**A `when` arm's body is a block**, as an `if` branch is, and the `{` after its patterns or guard begins it. The block's value is its last expression ([04](../04-types/enums.md#matching-with-when-and-choosing-with-if)). So an arm whose value is a closure literal writes it in parentheses.

**An `if`, a `when` or an `unsafe` block that starts a statement goes on with an operator or a member after it**, since each is an operand there as anywhere else. A line below joins it only as it would join any statement ([where statements end](../12-grammar.md#where-statements-end)):

```rayo
func fare(_ child: Bool) -> Int {
    if child { 2 } else { 4 } + 1    // the function's value: 3 or 5
}
```

**A `{` right after `when` begins its body, so that `when` has no subject.** A subject that is a closure literal is written in parentheses:

```rayo
when &action {
    .retry { attempt() }          // the arm's value is what attempt() returns
    else { ({ attempt() }) }      // a closure literal, in parentheses: the arm's value is the closure
}
when { … }                        // '{' right after 'when' begins the body: no subject
when ({ … }) { … }                // a closure literal as the subject, in parentheses
```

**A block's last expression can't start with `.` or `{` on a line that follows another statement**, since that line joins the one above ([where statements end](../12-grammar.md#where-statements-end)). An implicit member there is written in parentheses. A closure literal that is a block's value always is, since it is never a statement, and without them here it would be a trailing closure of the call above:

```rayo
let shown: DoorState = if open {
    playSound()
    (.open)                   // written '.open', this line would join the one above: 'playSound().open'
} else { .closed }

let onUse: () -> Void = if open {
    playSound()
    ({ shut() })              // written '{ shut() }', it would be a trailing closure of 'playSound()'
} else { ({ knock() }) }
```

**A `{` right after a trailing closure's `}` is a compile error**, though `postfix*` would read it as a call of the first call's result. So an unlabeled closure never follows a trailing closure, and a later one carries its label, as in `} recover: {` ([05](../05-protocols-generics-and-closures/functions-and-closures.md#trailing-closures)). To call a call's result with a closure, parenthesize the call, or bind the result first:

```rayo
makeHandler { copy cfg } { event in log(event) }        // error: a trailing closure after the first carries a label
(makeHandler { copy cfg })({ event in log(event) })     // calls the handler that makeHandler returns
```

**In any expression that a statement's block follows, a `{` always starts the block, never a trailing closure.** To pass a closure there, parenthesize the call:

```rayo
for x in alloc items.filter { $0.alive } { use(x) }      // error: '{ $0.alive }' is read as the loop's body
for x in alloc items.filter({ $0.alive }) { use(x) }    // the closure is inside the call's parentheses
```

**These are the expressions that a block follows:**

- **Conditions, subjects and tests**: the expressions after `if`, `while`, `when`, `for … in`, `using … =`, `static if` and `static for … in`, the patterns after `catch`, and a `when` arm's patterns or test.
- **`where` clauses before a block**: `for … where`, `static for … where`, `catch … where`, a `when` arm's `where` guard, and the `where` of a declaration.

**Where `else` follows instead of a block, closures work as usual**: in a `guard`'s conditions.

**In expression position, `unsafe` before `{` begins an `unsafe-block-expr`**, an unsafe block whose value is its last expression, not `unsafe` applied to a closure literal, which is written `unsafe ({ … })`. As a statement, `unsafe { … }` is an ordinary unsafe block, unless it ends in a value and is the whole body of a function whose declared result isn't `Void`, which returns that value ([05](../05-protocols-generics-and-closures/functions-and-closures.md)):

```rayo
let now = unsafe { platform_time_seconds() }      // an unsafe block, whose value is the call's
let clock = unsafe ({ platform_time_seconds() })  // 'unsafe' applied to a closure literal
unsafe { platform_set_audio_callback(onAudioEvent, nil) }   // a statement: an ordinary unsafe block
```

## Operators and punctuation

**A `!` in a type makes a `Result`, and a `!` after an operand forces an optional**, so the parser tells them apart by position alone. In a type, an identifier or a `(` after `!` begins the failure type. Any other token, such as a function's `{` or `where`, leaves the `!` bare ([10](../10-errors-and-safety/typed-errors.md#results)).

**`try`, `try?` and `try!` take the whole postfix chain after them**, as every prefix operator does. So `try f().x` takes the `x` of `f()`'s `Result`, and a member of the success value is written `(try f()).x` ([10](../10-errors-and-safety/typed-errors.md#propagating-errors-with-try)):

```rayo
let size = (try readText(path)).count    // the count of the String that readText succeeds with
let bad = try readText(path).count       // error: '.count' applies to the Result, which has no 'count'
```

**`alloc` takes the whole postfix chain after it, and `a.alloc` the postfix chain before it.** So `alloc x.clone()` allocates the clone, and `level.alloc xs.filter { … }` the filtered list from `level`. A `.alloc` after a postfix expression always begins an allocation, never a member access, since `alloc` is a keyword. The prefix operators come before it, so `try alloc Box(v)` is the fallible form of `alloc Box(v)`, and `try?` and `try!` apply to it as `try` does ([06](../06-memory-and-allocators/allocation-lifecycle.md#allocation-failure)).

**A `?` after an operand is always postfix optional chaining.**

**Whitespace tells the prefix and postfix range operators, as in `..<x` and `x...`, from the binary ones.** Between two operands, with whitespace on both sides or on neither, a range operator is binary. Attached to an operand on one side only, it is prefix or postfix, whatever is on its other side: whitespace, a bracket or punctuation. So `0 ..<3` is no range from `0` to `3`, and is a compile error. A comment counts as whitespace here, and so does a newline that ends no statement ([12](../12-grammar.md#where-statements-end)).

```rayo
let hp = target?.hp                 // '?' after an operand: optional chaining
let all = 0..<n                     // between two operands, with whitespace on neither side: binary
let tail = &xs[3...]                // attached to 3 only, and closed by ']': postfix
let head = &xs[..<n]                // attached to n only: prefix
```

**The prefix `&` makes a shared reference, and the prefix `mutable` a mutable one** ([01](../01-values-and-ownership/references.md#making-a-reference)). Each takes the whole postfix chain after it, as every prefix operator does, so `&enemies[0].pos` refers to the enemy's position, and `mutable world.enemies[i]` lends one enemy for change. Before an expression, `mutable` is that operator and means nothing else, so `mutable &p` reads as `mutable` of `&p`, which is a compile error ([01](../01-values-and-ownership/references.md#making-a-reference)). In a type, `mutable` begins a mutable reference, as in `mutable &Enemy`.

**An operator can be passed as a function value.** Bare, it is allowed only as a whole argument, as in `reduce(0, +)`. Elsewhere it is written in parentheses, `(+)`. The expected function type chooses the overload, using 05's bounded lookup ([05](../05-protocols-generics-and-closures/operators.md#operators)).

```rayo
let total = counts.reduce(0, +)         // a bare operator as a whole argument
let add: (Int, Int) -> Int = (+)        // anywhere else, in parentheses
```

**`<` both compares and opens generic arguments, and the parser tells the two apart without knowing what any name means.** In expression position, `identifier <` starts generic arguments only if both of these hold:

- the tokens up to the matching `>` parse as `generic-args`;
- the token after `>` is one of `(`, `.`, `)`, `]`, `,`, `:`, `;`, `?`, `!`, `{`, a newline, or an operator that can't begin an operand: `==`, `!=`, `&&`, `||` or `??`.

**Otherwise `<` is the comparison operator.**

```rayo
let xs = alloc List<Int>()                        // '<Int>' parses as generic arguments, and '(' follows
if a < b, c > d { … }                             // two comparisons: 'd' can't follow generic arguments
f(a < b, c > (d))                                 // a generic call 'a<b, c>(d)': written '(c > d)', it is two comparisons
static if T == List<Int> || T == Set<Int> { … }   // '||' can't begin an operand, so '<Int>' is generic arguments
```

**While generic arguments are being parsed, a `>>`, `>>=` or `>=` token is split into `>` followed by the rest.** That holds for generic arguments in a type, and for those after an `identifier <` that starts them:

```rayo
var b: Box<Int>= consume a                              // '>=' splits, so 'b' is a Box<Int>
let q = alloc SpscQueue<Shared<Snapshot>>(capacity: 3)  // '>>' splits, closing two argument lists
```

## Parentheses in types

**In a type, `(` has more than one reading.** It can open a function type's parameters, an error union, a tuple, or a single parenthesized type.

**Every `(` in a type is decided with the same bounded lookahead as generic arguments** ([above](#operators-and-punctuation)):

- **Function type parameters.** When the matching `)` is followed by `->`, the list is a function type's parameters, so `(IoError | ParseError) -> Void` takes one union parameter.
- **Error unions and tuples.** Otherwise `(A | B)` is an error union and `(A, B)` a tuple.
- **A single type.** A parenthesized single type without a label or a trailing comma is that type, not a one-element tuple, as `(&T)?` shows ([below](#references-and-unsized-types)).

```rayo
typealias OnError = (IoError | ParseError) -> Void    // ')' then '->': one error-union parameter
typealias Failure = (IoError | ParseError)            // an error union
typealias Hit = (target: Handle<Enemy>, damage: Float) // a tuple
typealias Count = (Int)                               // just Int, not a one-element tuple
typealias Single = (Int,)                             // a one-element tuple
```

**An expression names a type in two ways**: by a type name followed by a member, as in `Vertex.self`, `T.fields` and `Int.max`, or as an operand of `==` or `!=` that compares types, as in `T == List<Int>` ([05](../05-protocols-generics-and-closures/protocols-and-generics.md#value-parameters-and-type-values)).

**Any other type in an expression is parenthesized.** A `(` in expression position begins such a type when what it holds starts as only a type can, with `*`, `any`, `some`, `@c` or `[ … of`, or when the matching `)` is followed by `.self`. Any other such type is named through a `typealias` first:

```rayo
let size = (*Int).size                // '*' starts as only a type can
let pair = (Int, Float).self          // ')' is followed by '.self'
typealias Pair = (Int, Float)
let p = Pair.construct { … }          // any other such type is named through a typealias
```

## References and unsized types

**A reference type takes every `?` after it, so `?` binds tighter than `&`.** `&T?` is a reference to an optional, and an optional reference is parenthesized as `(&T)?` ([01](../01-values-and-ownership/references.md#making-a-reference)). So an optional reference to elements is written `(&[T])?`, never `&[T]?`, which would refer to an optional run of elements.

**These follow from where `&` and `static` stand in the productions:**

- **Compositions.** An existential's composition takes every `&` after it, so `&any P & Sendable` is a reference to an `any P & Sendable`.
- **Static types.** `static` applies to the type that follows it, a reference included, so `static &Text` is a static reference to text, and an optional one is written `(static &Text)?`.
- **Results.** `!` applies after a reference, as it applies after `?`, so `&Mesh!LoadError` is a `Result` whose success value is a `&Mesh`.

**`[` in a type begins an inline array when `of` stands at its top level before the matching `]`, and the unsized `[T]` otherwise**, so `[4 of Float]` is an inline array and `[Float]` a run of elements ([01](../01-values-and-ownership/references.md#unsized-types)). In a generic argument, `[` begins a type, never an array literal.

**`Text`, the unsized run of UTF-8, is a type name of the standard library**, and parses as any other type name does ([01](../01-values-and-ownership/references.md#unsized-types)).

```rayo
let picked: (&Enemy)? = nil               // an optional reference
let slot: &Enemy? = spare                 // a reference to an optional: 'spare' is a local Enemy?
let name: (static &Text)? = nil           // an optional static reference to text
```

## Trailing commas

**Every comma-separated list closed by `)`, `]` or `>` allows a trailing comma**, as the productions show. With one, a parenthesized single expression or type, outside a call's arguments and a function type's parameters, is a one-element tuple, as `(x,)` and `(Int,)` are ([above](#parentheses-in-types)).

**A list that no bracket closes allows none**, such as a `let`'s names or a `case`'s. A line that ends in `,` runs on into the next ([12](../12-grammar.md#where-statements-end)), so the list goes on there, and a comma with no item after it is a compile error:

```rayo
let width = 4,
    height = 3          // the same 'let'
let depth = 2,          // error: a name is missing after the ','
```
