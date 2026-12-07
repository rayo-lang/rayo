import RayoSyntax

/// What the checks of these tests see in place of std's prelude: a prelude that declares nothing, so a checked
/// program holds the functions of the test's own source alone.
let standInPrelude = Parser.parse("").file
