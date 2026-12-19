import RayoSyntax
import RayoSyntaxTestSupport

/// What a test's check of a program that prints sees in place of std's prelude: std's three `print`s, each with an
/// empty body, so the checked program holds little beyond the test's own source.
public let standInPrelude = Parser.parse("""
    func print(_ x: Int) {}
    func print(_ x: UInt) {}
    func print(_ x: Bool) {}
    """).file

/// What a test's check of a program that doesn't print sees in place of std's prelude: nothing, so the checked
/// program holds the test's own source alone.
public let emptyPrelude = Parser.parse("").file
