import RayoCheckedProgram
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import Testing

struct EnumTests {
    @Test(arguments: [
        "enum Empty {}",
        "enum Empty { func value() -> Int { 1 } }",
        "enum E { case a() }",
        "enum E { case a, a }",
        "enum E { case a(n: Int, n: Bool) }",
        "enum E { case a }\nfunc f() -> E { E.a() }",
        "enum E { case a(n: Int) }\nfunc f(_ e: &E) { when &e { .a(wrong: _) {} } }",
    ])
    func `invalid case declarations and uses are rejected`(source: consuming String) {
        #expect(!errors(source).isEmpty)
    }

    @Test func `nested cases and complementary boolean literals together cover a payload`() {
        let source = """
            enum Flag { case off, on(Bool) }
            enum Event { case flag(Flag), stop }
            func code(_ event: &Event) -> Int {
                when &event {
                    .flag(.off), .stop { 0 }
                    .flag(.on(false)) { 1 }
                    .flag(.on(true)) { 2 }
                }
            }
            """
        #expect(errors(source) == [])
    }

    @Test func `enum cases share payload space after the tag`() {
        let source = """
            enum State { case idle, chase(Int), hit(amount: Int, critical: Bool) }
            struct Player(let state: State)
            """
        let checked = Checker.check(Parser.parse(source).file, seeing: standInPrelude, for: .host)
        #expect(checked.diagnostics.isEmpty)
        guard let state = checked.program.types.structs.first(where: { $0.name == "Player" })?.fields.first else {
            Issue.record("expected the player to store a state")
            return
        }
        let layout = checked.program.types.layout(of: state.type)
        #expect(layout.size == 24)
        #expect(layout.alignment == 8)
    }
}
