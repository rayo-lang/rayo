import Testing
import RayoIR
import RayoCheckedProgram
import RayoSource

// The tests write their IR as text. A test names the source ranges it checks on line 2, each at the column it numbers
// it by, as in `read %0 @2:3-2:3`; every other range is `@1:1-1:1`, ahead of them all.

/// The range at `column` of line 2, where a test names the uses it checks.
func at(_ column: Int) -> SourceRange {
    let location = SourceLocation(line: 2, column: column, offset: 0)
    return SourceRange(location, location)
}

/// The program `text` writes, which must read as Rayo IR and keep the rules of the IR that `stage` gives.
func parsedIR(_ text: String, from stage: IRStage) throws -> IRProgram {
    let program = try IRParser.program(from: text)
    if let violation = IRVerifier.verify(program, from: stage) { throw violation }
    return program
}

/// A program of `functions`, the first of them the one a run starts at, which declares a `Shot` of an Int `range` and
/// a `Hit`, and a `Hit` of an Int `damage`, with the primary initializer of each after the functions. It keeps the
/// rules of the IR that `stage` gives: lowering, for IR the ownership stage checks, or the ownership stage, for IR it
/// is expected to give.
func program(of functions: [(name: String, text: String)], from stage: IRStage) throws -> IRProgram {
    try parsedIR("""
        struct Shot {
          var range: Int
          var hit: Hit
        }
        struct Hit {
          var damage: Int
        }
        main "main.\(functions[0].name)"
        \(functions.map(\.text).joined(separator: "\n"))
        init "main.Shot(range: Int, hit: Hit)"(range: Int, hit: Hit) -> Shot
        init "main.Hit(damage: Int)"(damage: Int) -> Hit
        """, from: stage)
}

/// The function `name`, made of `blocks`, whose locals are the `var`s `x` (`%0`) and `y` (`%1`), the `let` `k` (`%2`)
/// and a temporary (`%3`), all Ints, then the `var`s `h` (`%4`), a `Hit`, `s` (`%5`), a `Shot`, `b` (`%6`), a Bool,
/// `a` (`%7`), two `Hit`s, a UInt temporary (`%8`), and the `var` `p` (`%9`), a pointer to an Int. It takes no
/// parameters, and returns `result`.
func function(
    _ blocks: String, named name: String = "f()", result: String = "Void",
) -> (name: String, text: String) {
    let text = """
        func "main.\(name)"() -> \(result) {
          var %0 x: Int @1:1-1:1
          var %1 y: Int @1:1-1:1
          let %2 k: Int @1:1-1:1
          temp %3: Int
          var %4 h: Hit @1:1-1:1
          var %5 s: Shot @1:1-1:1
          var %6 b: Bool @1:1-1:1
          var %7 a: [2 of Hit] @1:1-1:1
          temp %8: UInt
          var %9 p: *Int @1:1-1:1
        \(blocks)
        }
        """
    return (name, text)
}

/// Stores a new `Hit` in `h`, then a new `Shot` that takes it in `s`, which the source names at `column` of line 2, or
/// at `1:1` where there is none.
func storeShot(at column: Int? = nil) -> String {
    let range = column.map { "@2:\($0)-2:\($0)" } ?? "@1:1-1:1"
    return """
          %4 @1:1-1:1 = call "main.Hit(damage: Int)"(7) @1:1-1:1
          %5 \(range) = call "main.Shot(range: Int, hit: Hit)"(4, move %4 \(range)) @1:1-1:1
        """
}

/// The functions that the tests' blocks call, which have no bodies. Each `change` may change its first argument, and
/// the others borrow theirs. `kept` gives back a pointer, which may hold the address of the place it is lent.
let callees = [
    (name: "show(_: &Int)", text: #"func "main.show(_: &Int)"(_: &Int) -> Void"#),
    (name: "g(_: &Int, _: &Int)", text: #"func "main.g(_: &Int, _: &Int)"(_: &Int, _: &Int) -> Void"#),
    (name: "take(_: &Int, _: &Hit)", text: #"func "main.take(_: &Int, _: &Hit)"(_: &Int, _: &Hit) -> Void"#),
    (name: "double(_: &Int)", text: #"func "main.double(_: &Int)"(_: &Int) -> Int"#),
    (
        name: "change(_: mutable &Int, _: &Int)",
        text: #"func "main.change(_: mutable &Int, _: &Int)"(_: mutable &Int, _: &Int) -> Void"#,
    ),
    (
        name: "change(_: mutable &Int, _: &Hit)",
        text: #"func "main.change(_: mutable &Int, _: &Hit)"(_: mutable &Int, _: &Hit) -> Void"#,
    ),
    (name: "kept(_: mutable &Int)", text: #"func "main.kept(_: mutable &Int)"(_: mutable &Int) -> *Int"#),
]
