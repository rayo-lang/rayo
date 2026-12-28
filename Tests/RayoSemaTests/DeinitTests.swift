import RayoDiagnostics
import Testing

struct `The declaration of a 'deinit'` {
    @Test func `is an error outside a type's body, and the code after it is still checked`() {
        #expect(diagnostics("deinit { print(1) }\nfunc main() { lost() }").map(\.description) == [
            "1:1: error[E0447]: a 'deinit' belongs in a type's body, "
                + "since it says what destroying a value of the type does",
            "2:15: error[E0206]: 'lost' isn't declared",
        ])
    }

    @Test(arguments: ["struct S {\n    deinit {}\n}", "enum E {\n    case a\n    deinit {}\n}"])
    func `isn't supported in a type yet`(type: String) {
        #expect(errors("\(type)\nfunc main() {}") == [.unsupportedMember])
    }
}
