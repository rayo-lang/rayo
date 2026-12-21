public import RayoSyntax
public import RayoSource

/// The file the C-printing prelude is read as: the one after the compiled file, as std's prelude is.
public let cPrintingPreludeFile = SourceFileID(index: 1)

/// What a test's program sees in place of std's prelude where the test runs the program's code in its own process:
/// std's three `print`s, each of which calls a C function the test supplies, with `declarations` before them. A panic
/// in `declarations` names its line in `cPrintingPreludeFile`. Throws where `declarations` doesn't parse.
public func cPrintingPrelude(adding declarations: String = "") throws(RejectedSource) -> ParsedFile {
    let text = declarations + """

        func print(_ x: Int) { unsafe rayo_test_print_int(x) }
        func print(_ x: UInt) { unsafe rayo_test_print_uint(x) }
        func print(_ x: Bool) { unsafe rayo_test_print_bool(x) }
        extern(c) func rayo_test_print_int(_ x: Int)
        extern(c) func rayo_test_print_uint(_ x: UInt)
        extern(c) func rayo_test_print_bool(_ x: Bool)
        """
    let source = SourceFile(id: cPrintingPreludeFile, bytes: Array(text.utf8))
    let (file, syntaxErrors) = source.parse()
    guard let file, syntaxErrors.isEmpty else {
        throw RejectedSource(diagnostics: syntaxErrors)
    }
    return file
}
