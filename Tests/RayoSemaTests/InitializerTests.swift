import RayoDiagnostics
import Testing

struct `The declaration of an 'init'` {
    @Test func `is an error outside a type's body, and the code after it is still checked`() {
        #expect(diagnostics("init() { print(1) }\nfunc main() { lost() }").map(\.description) == [
            "1:1: error[E0460]: an 'init' belongs in a type's body, since it makes a value of the type",
            "2:15: error[E0206]: 'lost' isn't declared",
        ])
    }

    @Test(arguments: ["struct S(let n: Int) {", "enum S { case a"])
    func `in a type's body is reported as unsupported`(opening: String) {
        #expect(diagnostics("\(opening)\n    init(a: Int) {}\n}\nfunc main() {}").map(\.description) == [
            "2:5: error[E0275]: declarations in a type's body aren't supported",
        ])
    }
}
