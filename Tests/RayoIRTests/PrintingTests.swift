import RayoSource
import RayoSyntax
import Testing

@Suite("Printing the IR")
struct PrintingTests {
    @Test func `a range in a file other than the compiled one is printed after its file's index`() throws {
        // The prelude lies in the file after the compiled one, as std's does when `rayoc` compiles a program.
        let preludeFile = SourceFileID(index: 1)
        let source = SourceFile(id: preludeFile, bytes: Array("func show(_ n: Int) {}".utf8))
        let prelude = try #require(source.parse().file)
        try expectLowering(of: "func main() {\n    show(1)\n}", toMatch: "range-in-other-file", seeing: prelude)
    }

    @Test func `a C function is printed with its symbol and no body, and a call names it as any call does`() throws {
        let source = """
            func main() {
                let n = unsafe magnitude(-7)
            }
            extern(c) func magnitude(_ x: Int32) -> Int32
            """
        try expectLowering(of: source, toMatch: "c-function")
    }

    @Test func `a conversion is printed as a call of a built-in, named by its signature`() throws {
        try expectLowering(ofMain: "let u: UInt = 3\nlet n = Int(u)", toMatch: "conversion")
    }

    @Test func `a pointer type, a place at a pointer's address, and a pointer's methods are printed`() throws {
        let source = """
            func main() {
                var a: [4 of Int] = .init(repeating: 0)
                unsafe {
                    let p = ptr(to: mutable a[0])
                    let q = p.advanced(by: 2)
                    q.pointee = p.pointee + 5
                    let bytes = q.cast(to: UInt8.self)
                    let gap = p.distance(to: q)
                    let held = ptr(to: p)
                }
            }
            """
        try expectLowering(of: source, toMatch: "pointers")
    }
}
