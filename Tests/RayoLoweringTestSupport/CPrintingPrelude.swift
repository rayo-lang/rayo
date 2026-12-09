public import RayoSyntax
import RayoSource

/// What a test's program sees in place of std's prelude where the test runs the program's code in its own process:
/// std's three `print`s, each of which calls a C function the test supplies, with `declarations` before them. It is
/// read as a second file, as std's prelude is, so a panic in `declarations` names that file and its line there.
public func cPrintingPrelude(adding declarations: String = "") -> SourceFile {
    let text = declarations + """

        func print(_ x: Int) { unsafe rayo_test_print_int(x) }
        func print(_ x: UInt) { unsafe rayo_test_print_uint(x) }
        func print(_ x: Bool) { unsafe rayo_test_print_bool(x) }
        extern(c) func rayo_test_print_int(_ x: Int)
        extern(c) func rayo_test_print_uint(_ x: UInt)
        extern(c) func rayo_test_print_bool(_ x: Bool)
        """
    guard let file = Parser.parse(Array(text.utf8), in: SourceFileID(index: 1)).file else {
        preconditionFailure("a string is UTF-8")
    }
    return file
}
