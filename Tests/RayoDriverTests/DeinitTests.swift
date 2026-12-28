import RayoRuntime
import Testing

/// Types whose `deinit`s print, and functions that make and take their values.
private let torches = """

    struct Torch(let id: Int) {
        deinit { print(id) }
        func isLit() -> Bool { id > 0 }
    }
    struct Pair(var a: Torch, var b: Torch)
    struct Hero(let id: Int, var torch: Torch) {
        deinit {
            print(id)
            print(torch.isLit())
        }
    }
    func hero(_ id: Int) -> Hero { Hero(id: id, torch: Torch(id: id + 1)) }
    func take(_ torch: Torch) { consume torch }
    """

struct DeinitTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `a program destroys each value once, at the end of its scope or statement, main's before it exits`(
        mode: [String],
    ) {
        // `held` goes last, as `main` ends. The hero's `deinit` runs before its torch's.
        let source = """
            func main() {
                let held = Torch(id: 1)
                print(hero(10).id * 10)
                var torch = Torch(id: 2)
                print(torch.isLit())
                torch = Torch(id: 3)
                for n in 4...5 {
                    let each = Torch(id: n)
                    if n == 4 { take(consume each) }
                    print(0)
                }
                let pair = Pair(a: Torch(id: 6), b: consume torch)
                take(consume pair.a)
                print(held.isLit())
            }
            """ + torches
        let output = "100\n10\ntrue\n11\ntrue\n2\n4\n0\n0\n5\n6\ntrue\n3\n1\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a panic ends the program with no 'deinit' run, wherever it happens`(mode: [String]) {
        // The panic in a `deinit` ends the program as any other does.
        let around = """
            func main() {
                let torch = Torch(id: 1)
                print(half(0) + torch.id)
            }
            func half(_ n: Int) -> Int { 1 / n }
            """ + torches
        let inside = """
            func main() {
                let torch = Torch(id: 1)
                let bomb = Bomb(fuse: 0)
                print(torch.id + bomb.fuse)
            }
            struct Bomb(let fuse: Int) { deinit { print(1 / fuse) } }
            """ + torches
        let panicked = ProgramRuntime.panicExitCode
        #expect(run(around, options: mode) == CommandResult(
            exitCode: panicked,
            output: "",
            errors: "main.rayo:5:30: panic: division by zero\n",
        ))
        #expect(run(inside, options: mode) == CommandResult(
            exitCode: panicked,
            output: "1\n",
            errors: "main.rayo:6:45: panic: division by zero\n",
        ))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a 'deinit' gives back memory that C allocated`(mode: [String]) {
        // The buffer moves into `total`, which frees it as it returns.
        let source = """
            extern(c) func malloc(_ size: UInt) -> *Int
            extern(c) func free(_ p: *Int)
            struct Buffer(let start: *Int, let count: Int) {
                deinit {
                    unsafe free(start)
                    print(0 - count)
                }
                func at(_ i: Int) -> Int { unsafe start.advanced(by: i).pointee }
            }
            func main() {
                let buffer = Buffer(start: unsafe malloc(24), count: 3)
                for i in 0..<3 { unsafe { buffer.start.advanced(by: i).pointee = i * 7 } }
                print(total(consume buffer))
            }
            func total(_ buffer: Buffer) -> Int { buffer.at(0) + buffer.at(1) + buffer.at(2) }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "-3\n21\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `an enum's 'deinit' runs once for each value, before what its case holds is destroyed`(mode: [String]) {
        // The first match keeps its lamp whole, and the 'deinit' takes the torch of each lit one.
        let source = """
            enum Lamp {
                case lit(Torch), dark
                func isDark() -> Bool { when &self { .lit { false } .dark { true } } }
                deinit {
                    when consume self {
                        .lit(t) { take(consume t) }
                        .dark { print(0) }
                    }
                    print(7)
                }
            }
            func main() {
                var lamp = Lamp.lit(Torch(id: 1))
                when consume lamp {
                    .lit(t) { print(t.id * 10) }
                    .dark {}
                }
                lamp = .dark
                if lamp.isDark() { print(9) }
                lamp = .lit(Torch(id: 2))
                when &lamp {
                    .lit(t) { print(t.isLit()) }
                    .dark {}
                }
            }
            """ + torches
        let output = "10\n1\n7\n9\n0\n7\ntrue\n2\n7\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: output, errors: ""))
    }
}
