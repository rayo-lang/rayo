import RayoDiagnostics
import Testing

struct `The declaration of an 'extension'` {
    @Test func `is reported as unsupported, and the code after it is still checked`() {
        #expect(diagnostics("extension Int { func f() {} }\nfunc main() { lost() }").map(\.description) == [
            "1:1: error[E0464]: an 'extension' isn't supported yet",
            "2:15: error[E0206]: 'lost' isn't declared",
        ])
    }

    @Test(arguments: ["struct S(let n: Int) {", "enum S { case a"])
    func `is an error in a type's body`(opening: String) {
        #expect(diagnostics("\(opening)\n    extension Int {}\n}\nfunc main() {}").map(\.description) == [
            "2:5: error[E0275]: declarations in a type's body aren't supported",
        ])
    }
}
