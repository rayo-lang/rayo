import RayoLLVM
import Testing

@Suite("Running an array literal")
struct ArrayLiteralTests {
    @Test func `an array of scalars holds its elements in order`() throws {
        let source = """
            func main() {
                let a = [4, 5, 6]
                let b = [false, true]
                print(a[0])
                print(a[1])
                print(a[2])
                print(b[0])
                print(b[1])
            }
            """
        #expect(try run(source) == .init(printed: "4\n5\n6\nfalse\ntrue\n"))
    }

    @Test func `an array of structs holds a copy of each`() throws {
        let source = """
            func main() {
                let p = Pair(a: 1, b: 2)
                let t = Trio(a: 3, b: 4, c: true)
                var pairs = [copy p, copy p]
                let trios = [copy t, consume t]
                pairs[0].a = 9
                print(pairs[0].a)
                print(pairs[1].a)
                print(pairs[1].b)
                print(trios[1].b)
                print(trios[1].c)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "9\n1\n2\n4\ntrue\n"))
    }

    @Test func `an array of arrays holds each inner array whole`() throws {
        let source = """
            func main() {
                let row = [1, 2]
                var grid = [copy row, copy row]
                grid[1][0] = 3
                print(grid[0][0])
                print(grid[0][1])
                print(grid[1][0])
                print(grid[1][1])
            }
            """
        #expect(try run(source) == .init(printed: "1\n2\n3\n2\n"))
    }

    @Test func `an empty array stores nothing, and the program goes on`() throws {
        let source = """
            func main() {
                let a: [0 of Int] = []
                _ = consume a
                print(1)
            }
            """
        #expect(try run(source) == .init(printed: "1\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `an array whose elements read the array itself is built from the elements as they were`(build: Build) throws {
        // The array swaps its first two elements, so one built in place would read an element it had just written.
        let source = """
            func main() {
                var a = [1, 2, 3]
                a = [a[1], a[0], 9]
                print(a[0])
                print(a[1])
                print(a[2])
            }
            """
        #expect(try run(source, in: build) == .init(printed: "2\n1\n9\n"))
    }
}

@Suite("Running an array filled with copies of one value")
struct FilledArrayTests {
    @Test func `a filled array holds the value in each element, and a change to one leaves the others`() throws {
        let source = """
            func main() {
                var a: [3 of Int] = .init(repeating: 7)
                a[1] = 8
                print(a[0])
                print(a[1])
                print(a[2])
            }
            """
        #expect(try run(source) == .init(printed: "7\n8\n7\n"))
    }

    @Test func `an array filled with a struct holds a copy of it in each element`() throws {
        let source = """
            func main() {
                let t = Trio(a: 1, b: 2, c: true)
                var trios: [2 of Trio] = .init(repeating: copy t)
                trios[0].b = 5
                print(trios[0].b)
                print(trios[1].a)
                print(trios[1].b)
                print(trios[1].c)
                print(t.b)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "5\n1\n2\ntrue\n2\n"))
    }

    // A row of two Ints is copied whole, and one of three byte for byte.
    @Test(arguments: Build.allCases, [2, 3])
    func `an array filled with a value that partly overlaps it holds the value as it was before the fill`(
        build: Build,
        size: Int,
    ) throws {
        // The rows count from 1, and the value they are filled with starts at the second Int of the first row.
        let source = """
            func main() {
                var rows = [Row(ints: \(Array(1...size))), Row(ints: \(Array((size + 1)...(2 * size))))]
                let shifted = unsafe ptr(to: mutable rows[0].ints[1]).cast(to: Row.self)
                rows = .init(repeating: unsafe shifted.pointee)
                for i in 0..<\(size) {
                    print(rows[0].ints[UInt(i)])
                    print(rows[1].ints[UInt(i)])
                }
            }
            struct Row(var ints: [\(size) of Int])
            """

        // Both rows hold the Ints from 2 on.
        let expected = (2...(size + 1)).map { "\($0)\n\($0)\n" }.joined()
        #expect(try run(source, in: build) == .init(printed: expected))
    }

    @Test func `an array filled with no copies stores nothing, and the program goes on`() throws {
        let source = """
            func main() {
                let a: [0 of Int] = .init(repeating: 7)
                _ = consume a
                print(1)
            }
            """
        #expect(try run(source) == .init(printed: "1\n"))
    }
}

@Suite("Running arrays of values that take no memory")
struct EmptyElementTests {
    @Test(arguments: Build.allCases)
    func `a very long array of empty values is filled, copied, passed and held at once, like any other value`(
        build: Build,
    ) throws {
        // A loop that filled each element would never end, nor would LLVM's walk of each element of a value it loads
        // whole.
        let source = """
            func main() {
                let a: [9223372036854775807 of Empty] = .init(repeating: Empty())
                let h = Holder(n: 3, items: passed(copy a))
                let g = copy h
                print(g.n)
                print(g.items.count)
                let b = Box.full(copy h.items, 5)
                when consume b {
                    .full(items, n) {
                        print(items.count)
                        print(n)
                    }
                    .none { print(0) }
                }
                var passes = 0
                for e in consume a {
                    _ = consume e
                    passes += 1
                    if passes == 2 { break }
                }
                print(passes)
            }
            func passed(_ a: [9223372036854775807 of Empty]) -> [9223372036854775807 of Empty] { consume a }
            struct Empty
            struct Holder(var n: Int, var items: [9223372036854775807 of Empty])
            enum Box {
                case full([9223372036854775807 of Empty], Int)
                case none
            }
            """
        let printed = "3\n9223372036854775807\n9223372036854775807\n5\n2\n"
        #expect(try run(source, in: build) == .init(printed: printed))
    }

    @Test(arguments: Build.allCases)
    func `an array of as many empty values as a UInt counts is filled at once, and its elements lie at every index`(
        build: Build,
    ) throws {
        // Filling the array one element at a time would never end. The last element's index is above Int.max.
        let source = """
            func main() {
                var a: [18446744073709551615 of Empty] = .init(repeating: Empty())
                a[18446744073709551614] = Empty()
                print(length(of: a))
                var last = a.count - 1
                a[last] = Empty()
                print(last)
                last = last + 1
                a[last] = Empty()
                _ = consume a
            }
            func length(of a: &[18446744073709551615 of Empty]) -> UInt { a.count }
            struct Empty
            """
        let printed = "18446744073709551615\n18446744073709551614\n"
        let panic = "main.rayo:9:7: panic: index out of range\n"
        #expect(try run(source, in: build) == .init(printed: printed, panic: panic))
    }
}
