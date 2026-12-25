import Testing

struct ForLoopTests {
    @Test func `a loop's name that no code reads is an unread value`() throws {
        #expect(try errors(in: "func main() {\n    for i in 0..<3 {}\n}") == [
            "2:9: error[E0308]: the value assigned to 'i' is never read",
        ])
        #expect(try errors(in: "func main() {\n    for i in 0..<3 where i > 0 {}\n    for _ in 0..<3 {}\n}") == [])
    }

    @Test(arguments: ["0..<3", "0...3"])
    func `a local assigned only in a loop's body isn't assigned after the loop`(range: String) throws {
        let source = """
            func main() {
                let x: Int
                for _ in \(range) {
                    x = 1
                    break
                }
                show(x)
            }
            """
        #expect(try errors(in: source) == ["7:10: error[E0305]: 'x' isn't initialized on every path"])
    }

    @Test(arguments: ["0..<3", "0...3"])
    func `a move in a loop's body of a local declared outside it may have happened in an earlier pass`(
        range: String,
    ) throws {
        let source = """
            func main() {
                let shot = Shot(range: 1, hit: Hit(damage: 2))
                for _ in \(range) {
                    _ = consume shot
                }
            }
            """
        #expect(try errors(in: source) == [
            "4:13: error[E0303]: 'shot' may have been moved",
            "4:13: note: moved here",
        ])
    }

    @Test func `a loop reads its bounds before the first pass, so the body may change their places`() throws {
        let source = """
            func main() {
                var n = 3
                for i in 0..<n {
                    n = i
                    show(n)
                }
            }
            """
        #expect(try errors(in: source) == [])
    }
}
