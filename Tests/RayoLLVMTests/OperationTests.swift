import RayoLLVM
import Testing

@Suite("Running a unary operator on a local's value")
struct UnaryOperationTests {
    @Test func `a checked negation of an Int gives its negative`() throws {
        let source = """
            func main() {
                let x = 5
                print(-x)
            }
            """
        #expect(try run(source) == .init(printed: "-5\n"))
    }

    @Test func `not flips a Bool`() throws {
        let source = """
            func main() {
                let b = true
                let c = !b
                print(c)
                print(!c)
            }
            """
        #expect(try run(source) == .init(printed: "false\ntrue\n"))
    }
}

@Suite("Running a binary operator on locals' values")
struct BinaryOperationTests {
    @Test func `arithmetic computes on its operands' values`() throws {
        let source = """
            func main() {
                let x = 7
                let y = x - 10
                print(y)
                print(y * x)
            }
            """
        #expect(try run(source) == .init(printed: "-3\n-21\n"))
    }

    @Test func `a comparison gives a Bool, ordering its operands as their type does`() throws {
        // As Ints, -1 is less than 1; as UInts, the bits of -1 are UInt.max, which is greater.
        let source = """
            func main() {
                let x = -1
                let y: UInt = 18446744073709551615
                print(x < 1)
                print(y < 1)
            }
            """
        #expect(try run(source) == .init(printed: "true\nfalse\n"))
    }

    @Test func `a checked addition that overflows panics at the addition, after what the program printed`() throws {
        let source = """
            func main() {
                let x = 9223372036854775807
                print(x)
                print(x + 1)
            }
            """
        let panic = "main.rayo:4:11: panic: integer overflow\n"
        #expect(try run(source) == .init(printed: "9223372036854775807\n", panic: panic))
    }

    @Test func `a checked addition that overflows wraps where the build doesn't check overflow`() throws {
        let source = """
            func main() {
                let x = 9223372036854775807
                print(x + 1)
            }
            """
        #expect(try run(source, in: .release) == .init(printed: "-9223372036854775808\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `a division by zero panics at the division, in every build`(build: Build) throws {
        let source = """
            func main() {
                let zero = 0
                print(7 / zero)
            }
            """
        #expect(try run(source, in: build) == .init(printed: "", panic: "main.rayo:3:11: panic: division by zero\n"))
    }
}
