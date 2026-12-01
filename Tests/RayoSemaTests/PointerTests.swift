import Testing
import RayoDiagnostics

struct PointerTypeTests {
    @Test(arguments: [
        "func f(_ p: *Int) -> *Int { p }",
        "func f(_ p: **S) -> *S { unsafe p.pointee }\nstruct S(var p: *Int, let a: [2 of *Bool])",
        "func f() {\n    var p: *[2 of Int]\n    let a: [1 of **S]\n}\nstruct S",
        "func f(_ n: &Node) -> Int { unsafe n.next.pointee.value }\nstruct Node(var value: Int, var next: *Node)",
    ])
    func `a pointer type may be a local's, a parameter's, a result's, a field's or an element's`(source: String) {
        #expect(errors("func main() {}\n" + source) == [])
    }

    @Test(arguments: [
        ("func f(_ p: *Q) {}", ErrorCode.notAType(name: "Q"), "Q"),
        ("func f(_ p: *()) {}", .voidPointee(type: "Void"), "()"),
        ("func f(_ p: **Void) {}", .voidPointee(type: "Void"), "Void"),
    ])
    func `a pointer's pointee type names a type that isn't Void`(
        declaration: String, expected: ErrorCode, covered: String,
    ) {
        let source = "func main() {}\n" + declaration

        // The one error is the pointee type's, and it covers that type.
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }
}
