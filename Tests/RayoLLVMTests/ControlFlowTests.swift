import RayoIR
import RayoLLVM
@testable import RayoOwnership
import Testing

@Suite("Running the terminators that pass control between a function's blocks")
struct ControlFlowTests {
    @Test(arguments: [Build.debug, .release])
    func `an access can begin in a higher numbered block than its use`(build: borrowing Build) throws {
        // Take the body of a `main` that lends a local to a call.
        let source = """
            func main() {
                let x = 42
                print(read(&x))
            }
            func read(_ x: &Int) -> Int { x }
            """
        var program = try executable(source).ir
        let main = try #require(program.product.main)
        var body = try #require(program.bodies[main])

        // Split the block after the borrow. The path runs from block zero to two to one.
        let entry = body.blocks[0]
        let begin = try #require(entry.statements.firstIndex { statement in
            if case .begin = statement {
                return true
            }
            return false
        })
        let statements = entry.statements
        let use = BasicBlock(statements: Array(statements.dropFirst(begin + 1)), terminator: entry.terminator)
        let borrow = BasicBlock(statements: [statements[begin]], terminator: .goto(BlockID(index: 1)))
        let setup = BasicBlock(statements: Array(statements.prefix(begin)), terminator: .goto(BlockID(index: 2)))
        body.blocks = [setup, use, borrow]
        program.bodies[main] = body

        // The program prints what it would with the block whole.
        #expect(try run(OwnershipCheckedModule(ir: program), in: copy build) == .init(printed: "42\n"))
    }

    @Test func `a goto goes on in its target block, skipping the blocks between`() throws {
        // The `if` ends in a goto past the `else` to the block after both.
        let source = """
            func main() {
                let b = true
                if b {
                    print(1)
                } else {
                    print(2)
                }
                print(3)
            }
            """
        #expect(try run(source) == .init(printed: "1\n3\n"))
    }

    @Test(arguments: [(true, "1\n"), (false, "2\n")])
    func `a branch goes on in its first target where its Bool is true, and in its second where it is false`(
        condition: Bool, printed: String,
    ) throws {
        let source = """
            func main() {
                let b = \(condition)
                if b {
                    print(1)
                } else {
                    print(2)
                }
            }
            """
        #expect(try run(source) == .init(printed: printed))
    }

    @Test(arguments: [Build.debug, .release])
    func `a loop runs its body until its condition is false, in every build`(build: Build) throws {
        // The header tests whether the count is below 3, and the body prints it and adds 1.
        let source = """
            func main() {
                var i = 0
                while i < 3 {
                    print(i)
                    i += 1
                }
            }
            """
        #expect(try run(source, in: build) == .init(printed: "0\n1\n2\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a branch on a constant goes on in the block the constant picks`(build: Build) throws {
        let source = """
            func main() {
                if false {
                    print(1)
                } else {
                    print(2)
                }
            }
            """
        #expect(try run(source, in: build) == .init(printed: "2\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a block that no path reaches ends in unreachable, which the program never reaches`(build: Build) throws {
        // `seven`'s second block follows its return, which no path reaches.
        let source = """
            func main() {
                print(seven())
            }
            func seven() -> Int {
                let x = 7
                return x
            }
            """
        #expect(try run(source, in: build) == .init(printed: "7\n"))
    }
}

@Suite("Running a return from a function")
struct ReturnTests {
    @Test func `a return with no value goes back to the caller, which goes on after the call`() throws {
        // `say` prints 1 and returns before it prints 2.
        let source = """
            func main() {
                say()
                print(3)
            }
            func say() {
                print(1)
                return
                print(2)
            }
            """
        #expect(try run(source) == .init(printed: "1\n3\n"))
    }

    @Test func `a return gives the caller a scalar, or both scalars of a small struct`() throws {
        let source = """
            func main() {
                print(yes())
                let p = pair()
                print(p.a)
                print(p.b)
            }
            func yes() -> Bool {
                true
            }
            func pair() -> Pair {
                Pair(a: 1, b: 2)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "true\n1\n2\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a large result is copied into the caller's slot, whichever value each return gives`(build: Build) throws {
        // `pick` returns one of its two arguments, so no local of its own is the result.
        let source = """
            func main() {
                let t = Trio(a: 1, b: 2, c: true)
                let u = Trio(a: 3, b: 4, c: false)
                let picked = pick(false, &t, &u)
                print(picked.a)
                print(picked.b)
                print(picked.c)
            }
            func pick(_ first: Bool, _ t: &Trio, _ u: &Trio) -> Trio {
                if first {
                    return copy t
                }
                return copy u
            }
            """
        #expect(try run(source + programStructs, in: build) == .init(printed: "3\n4\nfalse\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a large result built in the local every return gives reaches the caller whole`(build: Build) throws {
        // `make` builds its Trio in its local, and returns it on either path.
        let source = """
            func main() {
                let t = make(true)
                print(t.a)
                print(t.b)
                print(t.c)
            }
            func make(_ flag: Bool) -> Trio {
                var t = Trio(a: 5, b: 6, c: flag)
                if flag {
                    return consume t
                }
                t.a = 0
                return consume t
            }
            """
        #expect(try run(source + programStructs, in: build) == .init(printed: "5\n6\ntrue\n"))
    }
}
