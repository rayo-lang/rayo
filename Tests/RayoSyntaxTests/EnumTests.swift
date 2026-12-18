import RayoSyntax
import Testing

struct EnumTests {
    @Test(arguments: [".idle()", ".some(.idle())"])
    func `a case pattern cannot have empty parentheses`(pattern: consuming String) {
        let (_, diagnostics) = Parser.parse("func f() { when &s { \(pattern) {} } }")
        #expect(!diagnostics.isEmpty)
    }

    @Test func `when accepts grouped patterns, nested cases, guards and a fallback`() {
        let (_, diagnostics) = Parser.parse("""
            func speed(_ s: &State) -> Int {
                when &s {
                    .idle, .stunned { 0 }
                    .chase(.target(t), _) where t > 5 { 10 }
                    else { 4 }
                }
            }
            """)
        #expect(diagnostics.isEmpty)
    }

    @Test func `an enum can interleave grouped cases, payloads and methods`() {
        let (file, diagnostics) = Parser.parse("""
            enum State {
                case idle, stunned
                func speed() -> Int { 0 }
                case chase(Int, fast: Bool)
            }
            """)
        #expect(diagnostics.isEmpty)
        #expect(file.declarations.map(\.name) == ["State"])
        guard case .enumeration(let type)? = file.declarations.first else {
            Issue.record("expected an enum declaration")
            return
        }
        #expect(type.cases.map(\.name) == ["idle", "stunned", "chase"])
        #expect(type.cases.last?.payload.map(\.label) == [nil, "fast"])
        #expect(type.cases.last?.payload.map(\.type.spelling) == ["Int", "Bool"])
        #expect(type.members.map(\.name) == ["speed"])
    }
}
