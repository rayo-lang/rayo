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

/// A function that takes two pointers, beside which the bodies below stand as `main`'s.
private let pointers = "func show(_ a: *Int, _ b: *Int) {}\nstruct Holder(var p: *Int)"

struct UnsafePointerUseTests {
    @Test(arguments: [
        ("var x = 1\nlet p = ptr(to: x)\nprint(x)", ["ptr(to: x)"]),
        ("var x = 1\nlet p = ptr(to: mutable x)\nprint(x)", ["ptr(to: mutable x)"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\nprint(p.pointee)", ["p.pointee"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\np.pointee = 2", ["p.pointee"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\nlet a = unsafe p.pointee + p.pointee", ["p.pointee"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\nlet a = (unsafe p).pointee", ["(unsafe p).pointee"]),
    ])
    func `'ptr(to:)' and 'pointee' outside 'unsafe' are each reported where they stand`(
        body: String, covered: [String],
    ) {
        let source = mainSource(body) + "\n" + pointers
        let reported = diagnostics(source)
        let operations = covered.map { $0.hasPrefix("ptr") ? "ptr(to:)" : "pointee" }
        #expect(reported.map(\.code) == operations.map { .needsUnsafe(operation: $0) })
        #expect(coveredText(reported, in: source) == covered)
    }

    @Test(arguments: [
        "var x = 1\nunsafe {\nlet p = ptr(to: mutable x)\np.pointee = 5\n}\nprint(x)",
        "var x = 1\nlet v = unsafe {\nlet p = ptr(to: x)\np.pointee + 1\n}\nprint(v)",
        "var x = 1\nprint(unsafe ptr(to: x).pointee)",
        "var x = 1\nunsafe {\nlet p = ptr(to: mutable x)\nif x > 0 {\nwhile x < 3 {\np.pointee += 1\n}\n}\n}",
        "var x = 1\nlet p = unsafe ptr(to: x)\nunsafe {\nlet q = p\nshow(q, p)\n}",
    ])
    func `'ptr(to:)' and 'pointee' inside 'unsafe', however deep, report nothing`(body: String) {
        #expect(errors(mainSource(body) + "\n" + pointers) == [])
    }

    @Test func `a pointer is copied, stored and passed outside 'unsafe'`() {
        let body = "var x = 1\nlet p = unsafe ptr(to: x)\nlet q = p\nvar h = Holder(p: q)\nh.p = p\nshow(h.p, p)"
        #expect(errors(mainSource(body) + "\n" + pointers) == [])
    }
}

struct TemporaryAddressTests {
    @Test(arguments: [
        ("unsafe ptr(to: makeEnemy())", "makeEnemy()"),
        ("unsafe ptr(to: makeEnemy().hp)", "makeEnemy()"),
        ("unsafe ptr(to: 1)", "1"),
        ("unsafe ptr(to: copy x)", "copy x"),
        ("unsafe ptr(to: x + 1)", "x + 1"),
        ("unsafe ptr(to: unsafe { makeEnemy() })", "makeEnemy()"),
    ])
    func `the address of a value that no local holds is refused, since the value is dropped right after`(
        call: String, temporary: String,
    ) {
        let source = mainSource("var x = 1\nlet p = \(call)\nprint(x)") + "\n" + enemies
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.addressOfTemporary(temporary: temporary)])
        #expect(coveredText(reported, in: source) == [temporary])
    }

    @Test(arguments: [
        "unsafe ptr(to: x)", "unsafe ptr(to: mutable x)", "unsafe ptr(to: &x)", "unsafe ptr(to: unsafe x)",
        "unsafe ptr(to: party[1])", "unsafe ptr(to: mutable party[1].hp)", "unsafe ptr(to: ptr(to: x).pointee)",
    ])
    func `the address of a place that a local holds, or that lies at an address, is taken`(call: String) {
        let body = "var x = 1\nvar party = [makeEnemy(), makeEnemy()]\nlet p = \(call)\nprint(x)\nshow(party)"
        #expect(errors(mainSource(body) + "\n" + enemies) == [])
    }
}

/// A struct, and functions that make and show values of it, beside which the bodies above stand as `main`'s.
private let enemies = """
    struct Enemy(var hp: Int)
    func makeEnemy() -> Enemy { Enemy(hp: 1) }
    func show(_ party: &[2 of Enemy]) {}
    """
