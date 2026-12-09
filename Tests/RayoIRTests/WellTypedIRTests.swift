import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import RayoSyntax
import Testing

@Suite("IR that keeps its types")
struct WellTypedIRTests {
    @Test func `IR that keeps its types has no violation`() throws {
        let program = try lowered("""
            struct Pair(var count: Int, var flag: Bool)
            func twice(_ n: Int) -> Int { n * 2 }
            func main() {
                var pair = Pair(count: -twice(3) % 4, flag: !(1 < 2))
                pair.count += 1
                if pair.flag == false && pair.count != 0 { print(pair.count / 2) }
                while pair.count >= 0 { pair.count -= 1 }
                print(pair.flag)
            }
            """, seeing: standInPrelude)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `two C functions of one symbol and the same types, one C function to C, have no violation`() throws {
        // `f` is declared once in std's place, which `callF` calls, and once in the program, which `main` calls.
        let prelude = Parser.parse("""
            extern(c) func f(_ n: Int32) -> Bool
            func callF() -> Bool { unsafe f(1) }
            """).file
        let program = try lowered("""
            extern(c) func f(_ n: Int32) -> Bool
            func main() {
                _ = callF()
                _ = unsafe f(2)
            }
            """, seeing: prelude)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `a comparison of two pointers to one type has no violation`() throws {
        let program = try lowered("""
            func main() {
                var x = 1
                let p = unsafe ptr(to: x)
                let q = unsafe ptr(to: mutable x)
                _ = p == q
            }
            """)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }
}
