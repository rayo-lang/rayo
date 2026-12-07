import RayoSyntax

/// What the checks of these tests see in place of std's prelude: std's three `print`s, each with an empty body, so a
/// checked program holds little beyond the test's own source.
let standInPrelude = Parser.parse("""
    func print(_ x: Int) {}
    func print(_ x: UInt) {}
    func print(_ x: Bool) {}
    """).file
