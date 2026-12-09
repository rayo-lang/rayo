import RayoLLVM
import Testing

@Suite("Running the prelude's conversions between its integer types")
struct ConversionTests {
    @Test(arguments: [Build.debug, .release])
    func `a conversion of a value the target type holds keeps the value, in every build`(build: Build) throws {
        let source = """
            func main() {
                let u: UInt = 7
                let i = Int(u)
                print(i)
                print(UInt(i))
            }
            """
        #expect(try run(source, in: build) == .init(printed: "7\n7\n"))
    }

    @Test func `a conversion of a value the target type can't hold panics where the build checks overflow`() throws {
        let source = """
            func main() {
                let x = -1
                print(UInt(x))
            }
            """
        #expect(try run(source) == .init(printed: "", panic: "main.rayo:3:11: panic: integer overflow\n"))
    }

    // A debug build declares the panic only where its code may call it.
    @Test(arguments: [("Int16", "Int32"), ("UInt8", "Int16"), ("UInt32", "UInt"), ("Int32", "Int")])
    func `a conversion to a type that holds every value of the source checks nothing, even in a debug build`(
        source: String, target: String,
    ) throws {
        let program = """
            func main() {
                let x: \(source) = 7
                _ = \(target)(x)
            }
            """
        try withEmitted(executable(program)) { module in
            #expect(module.function(named: "rayo.panic") == nil)
        }
    }

    @Test func `a conversion of a value the target can't hold keeps its bits where overflow isn't checked`() throws {
        let source = """
            func main() {
                let u: UInt = 18446744073709551615
                print(Int(u))
            }
            """
        #expect(try run(source, in: .release) == .init(printed: "-1\n"))
    }
}
