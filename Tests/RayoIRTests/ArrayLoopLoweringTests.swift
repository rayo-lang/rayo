import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import Testing

@Suite("Lowering loops over arrays")
struct ArrayLoopLoweringTests {
    @Test(arguments: [("&a", "for-shared"), ("mutable a", "for-mutable"), ("consume a", "for-consumed")])
    func `each pass gives the name the element at the counter, and keeps the array until the next`(
        subject: String,
        snapshot: String,
    ) throws {
        let body = "var a = [1, 2, 3]\na[0] = 4\nfor n in \(subject) { print(n) }"
        try expectLowering(ofMain: body, toMatch: snapshot, seeing: standInPrelude)
    }

    @Test func `a 'break' and a 'return' use the array of each loop they leave, and take their value before`() throws {
        let source = """
            func main() { print(f([[1, 2], [3, 4]])) }
            func f(_ grid: [2 of [2 of Int]]) -> Int {
                for row in &grid {
                    for n in &row {
                        if n == 1 { break }
                        if n == 4 { return n }
                    }
                }
                return 0
            }
            """
        try expectLowering(of: source, toMatch: "for-nested-exits", seeing: standInPrelude)
    }

    @Test func `a 'return' in a loop reads an element before the array, and copies no call's result`() throws {
        let source = """
            func main() { print(f([1, 2])) }
            func f(_ a: [2 of Int]) -> Int {
                for n in &a {
                    if n == 1 { return next(n) }
                    return n
                }
                return 0
            }
            func next(_ n: Int) -> Int { n + 1 }
            """
        try expectLowering(of: source, toMatch: "for-returned-values", seeing: standInPrelude)
    }

    @Test(arguments: ["&a", "mutable a", "consume a", "copy a", "[4, 5]"])
    func `a loop over an array checks no index`(subject: String) throws {
        let source = "func main() {\nvar a = [1, 2]\na[0] = 3\nfor n in \(subject) { print(n) }\n}"
        let text = IRPrinter.text(of: try lowered(source, seeing: standInPrelude))
        #expect(text.contains("[%"))
        #expect(!text.contains("index"))
    }
}
