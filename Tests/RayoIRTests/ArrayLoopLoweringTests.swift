import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import Testing

@Suite("Lowering loops over arrays")
struct ArrayLoopLoweringTests {
    @Test(arguments: [("&a", "for-shared"), ("mutable a", "for-mutable")])
    func `each pass lends the name the element at the counter, and keeps the array until the next`(
        subject: String,
        snapshot: String,
    ) throws {
        let body = "var a = [1, 2, 3]\na[0] = 4\nfor n in \(subject) { print(n) }"
        try expectLowering(ofMain: body, toMatch: snapshot, seeing: standInPrelude)
    }

    @Test func `each pass over an owned array moves the next element out, and the loop's end drops the rest`() throws {
        let body = "var a = [1, 2, 3]\na[0] = 4\nfor n in consume a { print(n) }"
        try expectLowering(ofMain: body, toMatch: "for-consumed", seeing: standInPrelude)
    }

    @Test(arguments: ["consume a", "copy a", "[4, 5]"], ["n", "_"])
    func `a loop that owns its array moves each element out, and reads none`(subject: String, name: String) throws {
        let source = "func main() {\nvar a = [1, 2]\na[0] = 3\nfor \(name) in \(subject) { print(1) }\n}"
        let text = IRPrinter.text(of: try lowered(source, seeing: standInPrelude))
        #expect(text.contains(/move_next %\d+\[%\d+\.\.\.\]/))
        #expect(!text.contains(/read %\d+\[%/))
    }

    @Test func `a 'break' and a 'return' drop the elements left in the array of each loop they leave`() throws {
        let source = """
            func main() { print(f([[1, 2, 3], [4, 5, 6]])) }
            func f(_ grid: [2 of [3 of Int]]) -> Int {
                for row in consume grid {
                    for n in consume row {
                        if n == 1 { continue }
                        if n == 2 { break }
                        if n == 5 { return n }
                    }
                }
                return 0
            }
            """
        try expectLowering(of: source, toMatch: "for-consumed-exits", seeing: standInPrelude)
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

    @Test func `a loop that never ends keeps in use the subject of each loop around it`() throws {
        let source = """
            func main() {
                var grid = [[1, 2], [3, 4]]
                grid[0][0] = 5
                for row in &grid {
                    for _ in copy row {
                        while true {}
                    }
                }
            }
            """
        try expectLowering(of: source, toMatch: "for-around-endless-loop", seeing: standInPrelude)
    }

    @Test(arguments: ["&a", "mutable a", "consume a", "copy a", "[4, 5]"])
    func `a loop over an array checks no index`(subject: String) throws {
        let source = "func main() {\nvar a = [1, 2]\na[0] = 3\nfor n in \(subject) { print(n) }\n}"
        let text = IRPrinter.text(of: try lowered(source, seeing: standInPrelude))
        #expect(text.contains("[%"))
        #expect(!text.contains("index"))
    }
}
