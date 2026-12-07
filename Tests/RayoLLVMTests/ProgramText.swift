/// The structs the programs that the tests run build, with their primary initializers: a Pair of two Ints, which
/// passes and returns as its two scalars; a Trio of two Ints and a Bool, which is large, so it passes as a pointer and
/// returns through a slot; and a Box of a Pair and three Ints, whose fields lead to places of several steps.
let programStructs = """
    struct Pair {
      var a: Int
      var b: Int
    }
    struct Trio {
      var a: Int
      var b: Int
      var c: Bool
    }
    struct Box {
      var pair: Pair
      var items: [3 of Int]
    }
    init "main.Pair(a: Int, b: Int)"(a: Int, b: Int) -> Pair
    init "main.Trio(a: Int, b: Int, c: Bool)"(a: Int, b: Int, c: Bool) -> Trio

    """

/// The IR statement that prints the Int that `place` holds.
func printInt(_ place: String) -> String {
    printStatement(of: "Int", at: place)
}

/// The IR statement that prints the UInt that `place` holds.
func printUInt(_ place: String) -> String {
    printStatement(of: "UInt", at: place)
}

/// The IR statement that prints the Bool that `place` holds.
func printBool(_ place: String) -> String {
    printStatement(of: "Bool", at: place)
}

/// A call of the stand-in prelude's print of `type`, which takes a copy of the value `place` holds.
private func printStatement(of type: String, at place: String) -> String {
    #"_ = call "std.print(_: \#(type))"(read \#(place) @1:1-1:2) @1:1-1:2"#
}
