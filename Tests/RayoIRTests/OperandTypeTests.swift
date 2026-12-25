import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import RayoSource
import Testing

@Suite("The type of an operand")
struct OperandTypeTests {
    @Test func `a read of a field is of the field's type`() throws {
        // Lower a `main` whose first local is a Pair.
        let source = """
            struct Pair(var count: Int, var flag: Bool)
            func main() {
                let pair = Pair(count: 1, flag: true)
                print(pair.flag)
            }
            """
        let program = try lowered(source, seeing: standInPrelude)
        let main = program.body(at: try #require(program.product.main).index)

        // Read the Pair's second field.
        let somewhere = SourceCoordinate(line: 1, column: 1, offset: 0)
        let flagPlace = Place(root: .local(LocalID(index: 0)), steps: [.field(1)])
        let flag = Operand.read(flagPlace, at: RayoSource.SourceLocation(somewhere, somewhere))
        #expect(flag.type(in: main, types: program.types) == .bool)
    }
}
