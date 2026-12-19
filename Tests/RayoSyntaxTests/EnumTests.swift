import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct EnumTests {
    @Test(arguments: [".idle()", ".some(.idle())"])
    func `a case pattern cannot have empty parentheses`(pattern: consuming String) {
        let (_, diagnostics) = Parser.parse("func f() { when &s { \(pattern) {} } }")
        #expect(diagnostics.map(\.code) == [.emptyCasePattern])
    }

    @Test(arguments: [
        ("case 1", ErrorCode.missingCaseName(found: .token("1"))),
        ("case bad()", .missingType(found: .token(")"))),
        ("case bad(value: )", .missingType(found: .token(")"))),
    ])
    func `a malformed case leaves the next case and function intact`(
        line: consuming String, expected: consuming ErrorCode,
    ) {
        let (file, diagnostics) = Parser.parse("""
            enum Mode {
                \(line)
                case ready
            }
            func next() {}
            """)
        let codes = [consume expected]
        #expect(diagnostics.map(\.code) == codes)
        #expect(file.declarations.map(\.name) == ["Mode", "next"])
        guard case .enumeration(let mode)? = file.declarations.first else {
            Issue.record("expected the recovered enum")
            return
        }
        #expect(mode.cases.map(\.name) == ["ready"])
    }

    @Test func `a trailing comma belongs to the payload before the next grouped case`() {
        let (file, diagnostics) = Parser.parse("enum E { case data(Int, ok: Bool,), empty }")
        #expect(diagnostics.isEmpty)
        guard case .enumeration(let type)? = file.declarations.first else {
            Issue.record("expected an enum")
            return
        }
        #expect(type.cases.map(\.name) == ["data", "empty"])
        #expect(type.cases.map { $0.payload.count } == [2, 0])
        #expect(type.cases.first?.payload.map(\.label) == [nil, "ok"])
    }

    @Test(arguments: [
        ("when &s {}", ErrorCode.missingExpression(found: .token("}"))),
        ("when &s { .a where {} }", .missingExpression(found: .token("{"))),
        ("when &s { .a }", .missingBlock(found: .token("}"))),
        ("when &s { else {} .a {} }", .unclosedBlock(found: .token("."))),
    ])
    func `malformed arms identify the unexpected token`(body: consuming String, expected: consuming ErrorCode) {
        let (_, diagnostics) = Parser.parse("func f() { \(body) }")
        let code = consume expected
        #expect(diagnostics.first?.code == code)
    }

    @Test func `when accepts grouped patterns, nested cases, guards and a fallback`() {
        let (file, diagnostics) = Parser.parse("""
            func speed(_ s: &State) -> Int {
                when &s {
                    .idle, .stunned { 0 }
                    .chase(.target(t), _) where t > 5 { 10 }
                    else { 4 }
                }
            }
            """)
        #expect(diagnostics.isEmpty)
        guard case .function(let function)? = file.declarations.first,
              let expression = function.body.singleExpression, case .when(let match) = expression.kind,
              case .reference(let subject) = match.subject.kind, case .name("s") = subject.kind else {
            Issue.record("expected a match on &s")
            return
        }
        #expect(match.arms.map { $0.patterns.count } == [2, 1, 0])
        #expect(match.arms.map { $0.condition != nil } == [false, true, false])
        #expect(expression.children.count == 8)
        guard case .call(let callee, let parts)? = match.arms.dropFirst().first?.patterns.first?.kind,
              case .implicitMember("chase") = callee.kind,
              case .call(let nested, let bindings)? = parts.first?.value.kind,
              case .implicitMember("target") = nested.kind,
              case .name("t")? = bindings.first?.value.kind,
              case .name("_")? = parts.last?.value.kind else {
            Issue.record("expected .chase(.target(t), _)")
            return
        }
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
