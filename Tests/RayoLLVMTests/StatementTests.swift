import RayoLLVM
import Testing

@Suite("Running a computation that stores its value in a place")
struct ComputeTests {
    @Test func `a value computed into a local is what a later read of the local gives`() throws {
        let source = """
            func main() {
                var x = 5
                print(x)
                x = 6
                print(x)
            }
            """
        #expect(try run(source) == .init(printed: "5\n6\n"))
    }

    @Test func `a value computed into a field changes that field and leaves the other`() throws {
        let source = """
            func main() {
                var p = Pair(a: 1, b: 2)
                p.b = 7
                print(p.a)
                print(p.b)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "1\n7\n"))
    }

    @Test func `a value computed into an element at a constant index changes that element alone`() throws {
        let source = """
            func main() {
                var a = [1, 2, 3]
                a[1] = 9
                print(a[0])
                print(a[1])
                print(a[2])
            }
            """
        #expect(try run(source) == .init(printed: "1\n9\n3\n"))
    }

    @Test func `a value computed into an element at an index a local holds changes that element alone`() throws {
        let source = """
            func main() {
                var a = [1, 2, 3]
                let i: UInt = 2
                a[i] = 9
                print(a[0])
                print(a[1])
                print(a[2])
            }
            """
        #expect(try run(source) == .init(printed: "1\n2\n9\n"))
    }

    @Test func `a value computed into a place of several steps reaches the field or element they lead to`() throws {
        // A Box's Pair's second Int, and the last of its Ints.
        let source = """
            func main() {
                var box = Box(pair: Pair(a: 1, b: 2), items: [3, 4, 5])
                box.pair.b = 7
                box.items[2] = 8
                print(box.pair.a)
                print(box.pair.b)
                print(box.items[1])
                print(box.items[2])
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "1\n7\n4\n8\n"))
    }
}

@Suite("Running a computation whose value no place takes")
struct DroppedValueTests {
    @Test func `a dropped operand, array or struct changes nothing, and the program goes on`() throws {
        let source = """
            func main() {
                let x = 5
                _ = x
                _ = [x, 6]
                _ = Pair(a: x, b: 6)
                print(x)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "5\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a dropped index is still checked, so one outside the array panics, in every build`(build: Build) throws {
        let source = """
            func main() {
                let a = [1, 2, 3]
                let i: UInt = 5
                _ = a[i]
                print(1)
            }
            """
        #expect(try run(source, in: build) == .init(printed: "", panic: "main.rayo:4:11: panic: index out of range\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a dropped conversion that overflows still panics where overflow is checked, and goes on where it isn't`(
        build: Build,
    ) throws {
        let source = """
            func main() {
                let x = -1
                _ = UInt(x)
                print(1)
            }
            """
        let expected: InProcessJIT.Run = build == .debug
            ? .init(printed: "", panic: "main.rayo:3:9: panic: integer overflow\n")
            : .init(printed: "1\n")
        #expect(try run(source, in: build) == expected)
    }

    @Test(arguments: [
        (Build.debug, "1 /", 0, "division by zero"),
        (.release, "1 /", 0, "division by zero"),
        (.release, "1 %", 0, "remainder by zero"),
        (.debug, "1 +", 9_223_372_036_854_775_807, "integer overflow"),
    ])
    func `a dropped operator is still computed, so one that panics panics, in the builds where it panics`(
        build: Build, operation: String, operand: Int64, reason: String,
    ) throws {
        // The right operand is a local's, so the operator is computed when the program runs.
        let source = """
            func main() {
                let x = \(operand)
                _ = \(operation) x
                print(1)
            }
            """
        #expect(try run(source, in: build) == .init(printed: "", panic: "main.rayo:3:9: panic: \(reason)\n"))
    }
}

@Suite("Running the statements that only the ownership stage looks at")
struct OwnershipStatementTests {
    @Test func `a declared local holds the value a later statement stores in it`() throws {
        let source = """
            func main() {
                let x: Int
                x = 4
                print(x)
            }
            """
        #expect(try run(source) == .init(printed: "4\n"))
    }

    @Test func `a static read or modify access passed to a call passes the value of the place it reaches`() throws {
        let source = """
            func main() {
                var x = 4
                show(&x)
                x = 5
                change(mutable x)
            }
            func show(_ n: &Int) {
                print(n)
            }
            func change(_ n: mutable &Int) {
                print(n)
            }
            """
        #expect(try run(source) == .init(printed: "4\n5\n"))
    }
}
