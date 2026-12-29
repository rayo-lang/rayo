import Foundation
import RayoLLVMInstall
import Testing

struct UnusedValueTests {
    @Test("'_ =' drops a value on purpose, which is still computed")
    func dropped() {
        let source = """
            func main() {
                _ = say(1)
                _ = print(2)
                let x = 3
                _ = copy x
            }
            func say(_ x: Int) -> Int {
                print(x)
                return copy x
            }
            """
        #expect(run(source) == CommandResult(exitCode: 0, output: "1\n2\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'_ = copy' drops a copy of a struct or an array and leaves it whole, and 'consume' destroys it`(
        mode: [String],
    ) {
        let source = """
            func main() {
                let boss = Enemy(hp: 7, slots: [8, 9])
                _ = copy boss
                print(boss.hp)
                print(boss.slots[1])
                _ = consume boss
                let grid = [[1, 2], [3, 4]]
                _ = copy grid
                print(grid[1][0])
                consume grid
            }
            struct Enemy(var hp: Int, var slots: [2 of Int])
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "7\n9\n3\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a parameter that destroys its argument with 'consume' takes a value, a moved place or a copy`(
        mode: [String],
    ) {
        let source = """
            func main() {
                adopt(makeItem())
                let item = makeItem()
                adopt(copy item)
                print(item.slots[1])
                adopt(consume item)
                keepHP(makeItem())
            }
            func adopt(_ item: Item) {
                consume item
            }
            func keepHP(_ item: Item) {
                consume item.slots
                print(item.hp)
            }
            func makeItem() -> Item { Item(hp: 7, slots: [8, 9]) }
            struct Item(var hp: Int, var slots: [2 of Int])
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "9\n7\n", errors: ""))
    }

    @Test(arguments: [("check", ""), ("build", ""), ("run", "1\n")])
    func `a parameter that no code reads is a warning, with which 'rayo' checks, builds and runs the program`(
        command: String,
        output: String,
    ) throws {
        // The warning goes to standard error, apart from what the program prints.
        let source = "func main() {\n    log(5)\n    print(1)\n}\nfunc log(_ line: Int) { }"
        try withTemporaryDirectory { directory in
            _ = try save(source, as: "main.rayo", in: directory)
            let shown = """
                main.rayo:5:12: warning[E0318]: the parameter 'line' is never read; write '_ = line' to drop it

                """
            let expected = CommandResult(exitCode: 0, output: output, errors: shown)
            #expect(rayo([command, "main.rayo"], in: directory) == expected)

            // Only a build leaves the program behind.
            let executable = directory.appendingPathComponent(Executable.fileName("main"))
            #expect(FileManager.default.fileExists(atPath: executable.path) == (command == "build"))
        }
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a parameter that no code reads destroys its argument as its function ends, on each path out`(
        mode: [String],
    ) {
        // `replace` destroys its argument where it assigns over it, and the new value as it ends.
        let source = """
            func main() {
                keep(Torch(id: 1))
                leave(Torch(id: 2), true)
                leave(Torch(id: 3), false)
                keepBoth(Pair(a: Torch(id: 4), b: Torch(id: 5)))
                replace(Torch(id: 6))
            }
            struct Torch(let id: Int) { deinit { print(id) } }
            struct Pair(var a: Torch, var b: Torch)
            func keep(_ torch: Torch) { print(10) }
            func leave(_ torch: Torch, _ early: Bool) {
                if early { return }
                print(20)
            }
            func keepBoth(_ pair: Pair) { print(30) }
            func replace(_ torch: Torch) {
                print(40)
                torch = Torch(id: 7)
                print(torch.id * 10)
            }
            """
        let result = run(source, options: mode)
        #expect(result.exitCode == 0)
        #expect(result.output == "10\n1\n2\n20\n3\n30\n5\n4\n40\n6\n70\n7\n")
        #expect(result.errors.matches(of: /warning\[E0318\]/).count == 4)
    }
}
