import RayoLLVM
import Testing

@Suite("Running a call of a function the program declares")
struct CallTests {
    @Test func `a call stores the scalar its function returns in the destination`() throws {
        // `double` prints the Int it is passed, then `main` prints what it returns.
        let source = """
            func main() {
                print(double(21))
            }
            """
        #expect(try run(source + functions + programStructs) == .init(printed: "21\n42\n"))
    }

    @Test func `two modules' functions of one name are two LLVM functions, each with its own symbol`() throws {
        // Each module's `show` prints its argument plus a number of its own, so the output says which ran. std's
        // `showInStd` calls std's own.
        let source = """
            func main() {
                show(1)
                showInStd(1)
            }
            func show(_ n: Int) {
                print(n + 10)
            }
            """
        let prelude = """
            func show(_ n: Int) {
                print(n + 20)
            }
            func showInStd(_ n: Int) {
                show(n)
            }
            """
        let program = try executable(source, preludeAdding: prelude)
        try withEmitted(program) { module in
            #expect(module.function(named: ".Y4mainF4show0N3std3IntEE") != nil)
            #expect(module.function(named: ".Y3stdF4show0NB_3IntEE") != nil)
        }
        #expect(try run(program) == .init(printed: "11\n21\n"))
    }

    @Test func `a panic names the path of the file its code is written in, and its position there`() throws {
        // std's `showQuotient`, written in the program's second file, divides 7 by its argument at 2:11 there, and
        // `main` calls it with zero.
        let source = """
            func main() {
                showQuotient(0)
            }
            """
        let prelude = """
            func showQuotient(_ n: Int) {
                print(7 / n)
            }
            """
        let run = try run(executable(source, preludeAdding: prelude))
        #expect(run == .init(printed: "", panic: "other.rayo:2:11: panic: division by zero\n"))
    }

    @Test func `a call stores both scalars of a small struct its function returns in the destination`() throws {
        let source = """
            func main() {
                let p = Pair(a: 1, b: 2)
                let q = swapped(&p)
                print(q.a)
                print(q.b)
            }
            """
        #expect(try run(source + functions + programStructs) == .init(printed: "2\n1\n"))
    }

    @Test func `a call writes a large struct its function returns into the destination, through its slot`() throws {
        let source = """
            func main() {
                let t = trio(5)
                print(t.a)
                print(t.b)
                print(t.c)
            }
            """
        #expect(try run(source + functions + programStructs) == .init(printed: "5\n6\ntrue\n"))
    }

    @Test func `a large argument passes the place an access reaches`() throws {
        // `sum` reads the Trio's two Ints through the pointer it is passed.
        let source = """
            func main() {
                let t = Trio(a: 3, b: 4, c: false)
                print(sum(&t))
            }
            """
        #expect(try run(source + functions + programStructs) == .init(printed: "7\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a large result whose argument reads the destination is built from the argument as it was`(
        build: Build,
    ) throws {
        // `swapped` writes its result's first Int before it reads the argument's first, so a result written straight
        // into the Trio it reads would read the Int it just wrote.
        let source = """
            func main() {
                var t = Trio(a: 1, b: 2, c: true)
                t = swapped(&t)
                print(t.a)
                print(t.b)
                print(t.c)
            }
            """
        #expect(try run(source + functions + programStructs, in: build) == .init(printed: "2\n1\nfalse\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a large result is built from what a pointer to its destination reads there before the call`(
        build: Build,
    ) throws {
        // `reversed` calls itself, so a release build keeps the call, which writes a result of 16 Ints as it reads the
        // 16 Ints of `row` through the pointer.
        let source = """
            func main() {
                var row = counted(1)
                let p = unsafe ptr(to: mutable row)
                row = reversed(p, after: 3)
                print(row.c[2])
                print(row.d[0])
                print(row.d[3])
            }
            func counted(_ n: Int) -> Row {
                if n > 1 {
                    return counted(n - 1)
                }
                return Row(a: [n, 2, 3, 4], b: [5, 6, 7, 8], c: [9, 10, 11, 12], d: [13, 14, 15, 16])
            }
            func reversed(_ p: *Row, after n: Int) -> Row {
                if n > 0 {
                    return reversed(p, after: n - 1)
                }
                return unsafe Row(
                    a: [p.pointee.d[3], p.pointee.d[2], p.pointee.d[1], p.pointee.d[0]],
                    b: [p.pointee.c[3], p.pointee.c[2], p.pointee.c[1], p.pointee.c[0]],
                    c: [p.pointee.b[3], p.pointee.b[2], p.pointee.b[1], p.pointee.b[0]],
                    d: [p.pointee.a[3], p.pointee.a[2], p.pointee.a[1], p.pointee.a[0]]
                )
            }
            struct Row(var a: [4 of Int], var b: [4 of Int], var c: [4 of Int], var d: [4 of Int])
            """
        #expect(try run(source, in: build) == .init(printed: "6\n4\n1\n"))
    }

    @Test func `a call with no destination still runs its function, whatever its result`() throws {
        // `double` prints the Int it is passed, and `trio` adds 1 to the one it is passed, which overflows.
        let source = """
            func main() {
                _ = double(1)
                _ = trio(9223372036854775807)
            }
            """
        let panic = "main.rayo:16:19: panic: integer overflow\n"
        #expect(try run(source + functions + programStructs) == .init(printed: "1\n", panic: panic))
    }

    /// The functions that `main` calls: `double`, which prints an Int and returns twice it; `swapped`, which returns a
    /// Pair with its Ints swapped, or a Trio with its Ints swapped and its Bool false; `trio`, which returns a Trio of
    /// an Int, the next Int and true; and `sum`, which returns the sum of a Trio's Ints.
    private let functions = """

        func double(_ x: Int) -> Int {
            print(x)
            return x + x
        }
        func swapped(_ p: &Pair) -> Pair {
            Pair(a: p.b, b: p.a)
        }
        func swapped(_ t: &Trio) -> Trio {
            Trio(a: t.b, b: t.a, c: false)
        }
        func trio(_ x: Int) -> Trio {
            Trio(a: x, b: x + 1, c: true)
        }
        func sum(_ t: &Trio) -> Int {
            t.a + t.b
        }
        """
}

@Suite("Running a call of a struct's primary initializer")
struct InitializerCallTests {
    @Test func `a primary initializer builds a struct of its arguments, in the order of its fields`() throws {
        let source = """
            func main() {
                let t = Trio(a: 1, b: 2, c: true)
                print(t.a)
                print(t.b)
                print(t.c)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "1\n2\ntrue\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a struct whose arguments read its destination's fields is built from the fields as they were`(
        build: Build,
    ) throws {
        // Each struct swaps its two Ints, so one built in its destination would read an Int it had just written.
        let source = """
            func main() {
                var p = Pair(a: 1, b: 2)
                p = Pair(a: p.b, b: p.a)
                var t = Trio(a: 3, b: 4, c: true)
                t = Trio(a: t.b, b: t.a, c: false)
                print(p.a)
                print(p.b)
                print(t.a)
                print(t.b)
            }
            """
        #expect(try run(source + programStructs, in: build) == .init(printed: "2\n1\n4\n3\n"))
    }
}
