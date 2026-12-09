import RayoLLVM
import Testing

@Suite("Running reads and stores of an array's elements")
struct ElementTests {
    @Test(arguments: [Build.debug, .release])
    func `an index outside the array panics at the index, in every build`(build: Build) throws {
        let source = """
            func main() {
                let a = [1, 2, 3]
                let i: UInt = 3
                print(1)
                print(a[i])
            }
            """
        let panic = "main.rayo:5:13: panic: index out of range\n"
        #expect(try run(source, in: build) == .init(printed: "1\n", panic: panic))
    }

    @Test(arguments: [Build.debug, .release])
    func `an index inside the array reads and writes the element at it, in every build`(build: Build) throws {
        let source = """
            func main() {
                var a = [1, 2, 3]
                let i: UInt = 2
                print(a[i])
                a[i] = 9
                print(a[2])
            }
            """
        #expect(try run(source, in: build) == .init(printed: "3\n9\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `an array read whole after one of its elements changes holds the new element beside the others`(
        build: Build,
    ) throws {
        // The element at index 1 changes twice, the second time in place, then the array is passed whole to `total`
        // and moved whole into another local.
        let source = """
            func main() {
                var a = [1, 2]
                let i: UInt = 1
                a[i] = 7
                a[i] += 10
                print(total(&a))
                let b = consume a
                print(b[0])
                print(b[1])
            }
            func total(_ a: &[2 of Int]) -> Int {
                a[0] + a[1]
            }
            """
        #expect(try run(source, in: build) == .init(printed: "18\n1\n17\n"))
    }

    @Test(arguments: [Build.debug, .release])
    func `an index outside the array panics before the element it would reach is written`(build: Build) throws {
        // The index is checked in the statement before the store whose place leads through it, so the panic comes
        // before the store, and before the print after it.
        let source = """
            func main() {
                var a = [1, 2, 3]
                let i: UInt = 3
                a[i] = 9
                print(a[0])
            }
            """
        #expect(try run(source, in: build) == .init(printed: "", panic: "main.rayo:4:7: panic: index out of range\n"))
    }
}
