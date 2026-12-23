import Testing
import RayoDiagnostics

struct MoveTests {
    @Test func `a move out of a borrowed parameter waits to be reported until the program checks`() {
        let source = """
            func f(x: &Int) {
                let y = consume x
                let z: Bool = 1
            }
            func main() {
                let x = 1
                f(x: x)
            }
            """
        #expect(diagnostics(source).map(\.code) == [.typeMismatch(expected: "Bool", found: "Int")])
    }
}
