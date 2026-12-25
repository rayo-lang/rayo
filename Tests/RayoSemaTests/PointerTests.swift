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

/// The error a `pointee` outside `unsafe` reports.
private let pointeeNeedsUnsafe =
    "error[E0403]: 'pointee' needs 'unsafe'; write 'unsafe' before it, or put it in an 'unsafe' block"

struct UnsafePointerUseTests {
    @Test(arguments: [
        ("var x = 1\nlet p = ptr(to: x)\nprint(x)", ["ptr(to: x)"]),
        ("var x = 1\nlet p = ptr(to: mutable x)\nprint(x)", ["ptr(to: mutable x)"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\nprint(p.pointee)", ["pointee"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\np.pointee = 2", ["pointee"]),
        ("var x = 1\nlet p = unsafe ptr(to: x)\nlet a = (unsafe p).pointee", ["pointee"]),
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

    @Test func `'unsafe' before a sum covers only its first operand, so the second's 'pointee' is reported`() {
        let body = "var x = 1\nlet a = unsafe ptr(to: x)\nlet b = unsafe ptr(to: x)\n"
            + "print(unsafe a.pointee + b.pointee)"
        #expect(errorLines(inMain: body) == ["5:28: \(pointeeNeedsUnsafe)"])
    }

    @Test func `each 'pointee' of a pointer to a pointer outside 'unsafe' is reported at its own name`() {
        let body = "var x = 1\nlet p = unsafe ptr(to: mutable x)\nlet pp = unsafe ptr(to: p)\npp.pointee.pointee = 3"
        #expect(errorLines(inMain: body) == ["5:4: \(pointeeNeedsUnsafe)", "5:12: \(pointeeNeedsUnsafe)"])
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

struct UntypedAddressTests {
    @Test(arguments: [
        ("[]", ErrorCode.emptyArrayLiteral, "[]"),
        (".foo", .implicitMemberWithoutType(name: "foo"), ".foo"),
        (".init(repeating: 0)", .implicitMemberWithoutType(name: "init"), ".init"),
    ])
    func `an argument that settles to no type reports that as it settles, inside 'unsafe' or out`(
        argument: String, expected: ErrorCode, covered: String,
    ) {
        for call in ["unsafe ptr(to: \(argument))", "ptr(to: \(argument))"] {
            let source = mainSource("let p = \(call)")
            let reported = diagnostics(source).filter { $0.code != .needsUnsafe(operation: "ptr(to:)") }
            #expect(reported.map(\.code) == [expected])
            #expect(coveredText(reported, in: source) == [covered])
        }
    }

    @Test(arguments: ["[]", ".foo"])
    func `an argument with no type isn't reported beside one that fails`(argument: borrowing String) {
        let source = mainSource("let p = unsafe ptr(to: \(argument), nope)")
        #expect(errors(source) == [.notDeclared(name: "nope")])
    }
}

/// Locals of two types, and pointers to them, beside which each statement below stands in `main`.
private let pointersToLocals = """
    var x = 1
    var y = 2
    var z = true
    let p = unsafe ptr(to: x)
    let q = unsafe ptr(to: y)
    let b = unsafe ptr(to: z)
    """

struct PointerComparisonTests {
    @Test(arguments: ["print(p == q)", "print(p != q)", "print(p == p)"])
    func `two pointers to one type compare with '==' and '!=' outside 'unsafe'`(comparison: String) {
        #expect(errors(mainSource("\(pointersToLocals)\n\(comparison)\nprint(b != b)")) == [])
    }

    @Test(arguments: [
        ("print(p == b)", ErrorCode.operandsDiffer(op: "==", left: "*Int", right: "*Bool")),
        ("print(p != b)", .operandsDiffer(op: "!=", left: "*Int", right: "*Bool")),
        ("print(p < q)", .integerOperands(op: "<", left: "*Int", right: "*Int")),
        ("print(p >= q)", .integerOperands(op: ">=", left: "*Int", right: "*Int")),
    ])
    func `pointers to two types don't compare, and no pointers order`(comparison: String, expected: ErrorCode) {
        #expect(errors(mainSource("\(pointersToLocals)\n\(comparison)\nprint(b != b)")) == [expected])
    }
}

struct PointerMemberCallTests {
    @Test(arguments: [
        ("let r = unsafe ptr(to: missing)\nprint(r.distance(to: p))", ErrorCode.notDeclared(name: "missing"),
         "missing"),
        ("print(nope.distance(to: p))", .notDeclared(name: "nope"), "nope"),
    ])
    func `a method called through a base that failed reports nothing more`(
        statements: String, expected: ErrorCode, covered: String,
    ) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }

    // A pointer has methods as well as its `pointee`, so a name it lacks is no member, whether it is called or not.
    @Test(arguments: ["print(p.foo(1))", "print(p.foo)", "unsafe { p.foo = 1 }", "let r = copy p.foo"])
    func `a name a pointer lacks is reported as no member of it, at the name`(statement: String) {
        let source = mainSource("\(pointersToLocals)\n\(statement)\nprint(p == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.noSuchMember(type: "*Int", name: "foo")])
        #expect(coveredText(reported, in: source) == ["foo"])
    }
}

struct PointerOffsetTests {
    @Test func `'advanced(by:)' outside 'unsafe' is reported where it stands`() {
        let source = mainSource("\(pointersToLocals)\nlet r = p.advanced(by: 1)\nprint(r == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.needsUnsafe(operation: "advanced(by:)")])
        #expect(coveredText(reported, in: source) == ["p.advanced(by: 1)"])
    }

    @Test(arguments: [
        "let r = unsafe p.advanced(by: -1)\nprint(r == q)",
        "let n = 2\nprint(unsafe p.advanced(by: n).advanced(by: 1) == q)",
        "unsafe {\np.advanced(by: 1).pointee += 1\nprint(p.advanced(by: 0).pointee)\n}",
        "let h = Holder(p: unsafe b.advanced(by: 1))\nprint(h.p == b)",
    ])
    func `'advanced(by:)' inside 'unsafe' gives a pointer to the type its pointer points to`(statements: String) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        #expect(errors(source + "\nstruct Holder(let p: *Bool)") == [])
    }

    @Test(arguments: [
        ("let u: UInt = 1\nprint(unsafe p.advanced(by: u) == q)",
         ErrorCode.integerDoesntWiden(found: "UInt", expected: "Int"), "u"),
        ("print(unsafe p.advanced(1) == q)", .argumentLabel(expected: .label("by"), found: .none), "1"),
        ("print(unsafe p.advanced() == q)",
         .argumentCount(name: "advanced", takes: ArgumentCount(1), passes: 0), "p.advanced()"),
        ("print(unsafe p.advanced(by: 1) == b)",
         .operandsDiffer(op: "==", left: "*Int", right: "*Bool"), "unsafe p.advanced(by: 1) == b"),
        ("let f = p.advanced", .functionAsValue(name: "advanced"), "advanced"),
    ])
    func `'advanced(by:)' takes one Int, labeled 'by', gives a pointer of its own type, and must be called`(
        statements: String, expected: ErrorCode, covered: String,
    ) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: [
        ("print(unsafe p.advanced(by: 1) == p)", "advanced(by:)", "p.advanced(by: 1)"),
        ("print(p.distance(to: p))", "distance(to:)", "p.distance(to: p)"),
        ("let v = unsafe copy p[1]", "p[1]", "p[1]"),
        ("let v = unsafe copy p.pointee", "pointee", "pointee"),
        ("unsafe { p.pointee = Empty() }", "pointee", "pointee"),
    ])
    func `reaching or stepping over the values of a pointer to a type that takes no memory is reported`(
        statement: String, operation: String, covered: String,
    ) {
        let source = mainSource("var e = Empty()\nlet p = unsafe ptr(to: e)\n\(statement)") + "\nstruct Empty()"
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.emptyPointee(operation: operation, type: "Empty")])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test func `the error names the operation and the type whose size is zero`() {
        #expect(ErrorCode.emptyPointee(operation: "pointee", type: "Empty").message
            == "'pointee' needs a pointee type whose size isn't zero, and type Empty has size 0")
    }
}

struct PointerDistanceTests {
    @Test(arguments: [
        "print(p.distance(to: q))",
        "let d: Int = q.distance(to: p)\nprint(d + 1)",
        "print(b.distance(to: unsafe b.advanced(by: 2)) == 2)",
    ])
    func `'distance(to:)' gives an Int, outside 'unsafe'`(statements: String) {
        #expect(errors(mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")) == [])
    }

    @Test(arguments: [
        ("print(p.distance(to: b))", ErrorCode.typeMismatch(expected: "*Int", found: "*Bool"), "b"),
        ("print(p.distance(q))", .argumentLabel(expected: .label("to"), found: .none), "q"),
        ("print(p.distance(to: 1))", .typeMismatch(expected: "*Int", found: "Int"), "1"),
        ("let f = p.distance", .functionAsValue(name: "distance"), "distance"),
    ])
    func `'distance(to:)' takes a pointer to its own type, labeled 'to', and must be called`(
        statements: String, expected: ErrorCode, covered: String,
    ) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }
}

struct PointerIndexTests {
    @Test(arguments: [("print(p[1])", "p[1]"), ("p[0] = 3", "p[0]"), ("grow(mutable h.p[2])", "h.p[2]")])
    func `an element of a pointer outside 'unsafe' is reported where it stands`(statement: String, covered: String) {
        let source = mainSource("\(pointersToLocals)\nlet h = Holder(p: q)\n\(statement)\nprint(p == q)\nprint(b != b)")
            + "\n" + indexedPointers
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.needsUnsafe(operation: covered)])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: [
        "p[1] = 2\np[0] += p[1]\nlet i: UInt = 3\nprint(p[i])",
        "grow(mutable p[1])\nshow(p[1])\nlet c = copy p[2]\nprint(c)\nprint(ptr(to: p[2]) == q)",
        "let a = [p, q]\na[1][2] = 5\nprint(a[0][1])",
        "let h = Holder(p: q)\nh.p[1] = 4\ngrow(mutable h.p[0])\nb[2] = false",
    ])
    func `an element of a pointer inside 'unsafe' is a place that is read, written and lent`(statements: String) {
        let source = mainSource("\(pointersToLocals)\nunsafe {\n\(statements)\n}\nprint(p == q)\nprint(b != b)")
        #expect(errors(source + "\n" + indexedPointers) == [])
    }

    @Test(arguments: [
        ("let n = 1\nprint(unsafe p[n])", ErrorCode.indexNotUInt(found: "Int"), "n"),
        ("print(unsafe p[true])", .indexNotUInt(found: "Bool"), "true"),
        ("print(unsafe x[0])", .notIndexable(found: "Int"), "x"),
    ])
    func `a pointer is indexed by a UInt, and only a pointer or an array is indexed`(
        statements: String, expected: ErrorCode, covered: String,
    ) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }
}

/// A struct that holds a pointer in a `let` field, and functions that lend an Int, beside which the bodies above
/// stand as `main`'s.
private let indexedPointers = """
    struct Holder(let p: *Int)
    func grow(_ x: mutable &Int) {}
    func show(_ x: &Int) {}
    """

struct PointerCastTests {
    @Test(arguments: [
        "print(p.cast(to: Bool.self) == b)",
        "let c: *UInt8 = q.cast(to: UInt8.self)\nprint(c.cast(to: Int.self) == q)",
        "let h = Holder(p: p.cast(to: Bool.self))\nprint(h.p.cast(to: Holder.self).cast(to: Int.self) == p)",
        "print(unsafe p.cast(to: Holder.self).pointee.p == b)",
    ])
    func `'cast(to:)' gives a pointer to the type it names, outside 'unsafe'`(statements: String) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        #expect(errors(source + "\nstruct Holder(let p: *Bool)") == [])
    }

    @Test(arguments: [
        ("print(p.cast(to: Nope.self) == p)", ErrorCode.notAType(name: "Nope"), "Nope"),
        ("print(p.cast(to: x.self) == p)", .notAType(name: "x"), "x"),
        ("print(p.cast(to: Void.self) == p)", .voidPointee(type: "Void"), "Void"),
        ("print(p.cast(to: Int) == p)", .typeValueExpected(operation: "cast(to:)"), "Int"),
        ("print(p.cast(to: 1) == p)", .typeValueExpected(operation: "cast(to:)"), "1"),
        ("print(p.cast(to: Int.count) == p)", .typeValueExpected(operation: "cast(to:)"), "Int.count"),
        ("print(p.cast(by: Int.self) == p)", .argumentLabel(expected: .label("to"), found: .label("by")),
         "by: Int.self"),
        ("print(p.cast() == p)", .argumentCount(name: "cast", takes: ArgumentCount(1), passes: 0), "p.cast()"),
        ("print(p.cast(to: UInt8.self, 1) == p)", .argumentCount(name: "cast", takes: ArgumentCount(1), passes: 2),
         "p.cast(to: UInt8.self, 1)"),
        ("print(p.cast(to: Bool.self) == p)", .operandsDiffer(op: "==", left: "*Bool", right: "*Int"),
         "p.cast(to: Bool.self) == p"),
        ("let f = p.cast", .functionAsValue(name: "cast"), "cast"),
    ])
    func `'cast(to:)' takes one type, labeled 'to', and must be called`(
        statements: String, expected: ErrorCode, covered: String,
    ) {
        let source = mainSource("\(pointersToLocals)\n\(statements)\nprint(p == q)\nprint(b != b)")
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [expected])
        #expect(coveredText(reported, in: source) == [covered])
    }
}

struct TemporaryAddressTests {
    @Test(arguments: [
        ("unsafe ptr(to: makeEnemy())", "makeEnemy()"),
        ("unsafe ptr(to: mutable makeEnemy())", "makeEnemy()"),
        ("unsafe ptr(to: makeEnemy().hp)", "makeEnemy()"),
        ("unsafe ptr(to: 1)", "1"),
        ("unsafe ptr(to: copy x)", "copy x"),
        ("unsafe ptr(to: x + 1)", "x + 1"),
        ("unsafe ptr(to: unsafe { makeEnemy() })", "makeEnemy()"),
        ("unsafe ptr(to: unsafe mutable makeEnemy())", "makeEnemy()"),
        ("unsafe ptr(to: unsafe unsafe mutable makeEnemy().hp)", "makeEnemy()"),
        ("unsafe ptr(to: unsafe { mutable makeEnemy() })", "makeEnemy()"),
    ])
    func `the address of a value that no local holds is refused, since the value is dropped right after`(
        call: String, temporary: String,
    ) {
        let source = mainSource("var x = 1\nlet p = \(call)\nprint(x)") + "\n" + enemies
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.addressOfTemporary(temporary: temporary)])
        #expect(coveredText(reported, in: source) == [temporary])
    }

    @Test func `the address of a temporary names it, says it's dropped right after, and says to store it in a 'var'`() {
        let body = "let p = unsafe ptr(to: makeEnemy())\nprint(1)"
        let message = "error[E0404]: can't take the address of 'makeEnemy()', since it's dropped right after; store it "
            + "in a 'var' first"
        #expect(errorLines(inMain: body, beside: enemies) == ["2:24: \(message)"])
    }

    @Test(arguments: [
        "unsafe ptr(to: x)", "unsafe ptr(to: mutable x)", "unsafe ptr(to: &x)", "unsafe ptr(to: unsafe x)",
        "unsafe ptr(to: party[1])", "unsafe ptr(to: mutable party[1].hp)", "unsafe ptr(to: ptr(to: x).pointee)",
        "unsafe ptr(to: unsafe mutable x)", "unsafe ptr(to: unsafe { mutable party[0] })",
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

struct ChangeThroughPointerTests {
    @Test(arguments: [
        "let h = Holder(p: p)\nunsafe {\nh.p.pointee = 2\n}",
        "let h = Holder(p: p)\nunsafe {\nlet e = ptr(to: h)\ne.pointee.p.pointee += 1\n}",
        "let h = Holder(p: p)\nunsafe {\ngrow(mutable h.p.pointee)\n}",
        "let a = [p, p]\nunsafe {\na[1].pointee = 2\n}",
        "unsafe {\nmakeHolder(p).p.pointee = 2\n}",
        "let h = Holder(p: p)\nchange(h)",
        "let b = Box(cell: Cell(p: p), ps: [p])\nunsafe {\nb.cell.p.pointee = 2\nb.ps[0].pointee += 1\n}",
        "let b = Box(cell: Cell(p: p), ps: [p])\nunsafe {\ngrow(mutable b.cell.p.pointee)\ngrow(mutable b.ps[0][0])\n}",
    ])
    func `the place at a pointer's address changes, whatever holds the pointer`(body: borrowing String) {
        // Run the body between the pointer's declaration and a use of what it points at.
        let source = mainSource("var x = 1\nlet p = unsafe ptr(to: mutable x)\n\(body)\nprint(x)") + "\n" + holders

        // Every change is allowed.
        #expect(errors(source) == [])
    }

    @Test func `a 'let' field that holds a pointer can't change itself`() {
        let source = mainSource("var x = 1\nlet p = unsafe ptr(to: mutable x)\nvar h = Holder(p: p)\nh.p = p") + "\n"
            + holders
        #expect(errors(source) == [.changeOfLetField(field: "p")])
    }
}

/// A struct that holds a pointer in a `let` field, and one whose `let` fields hold a struct and an array that hold
/// pointers. Beside them, functions make the first, change what its pointer points at, and change an Int. The bodies
/// above stand as `main`'s.
private let holders = """
    struct Holder(let p: *Int)
    struct Cell(var p: *Int)
    struct Box(let cell: Cell, let ps: [1 of *Int])
    func makeHolder(_ p: *Int) -> Holder { Holder(p: p) }
    func change(_ h: &Holder) { unsafe { h.p.pointee = 3 } }
    func grow(_ x: mutable &Int) {}
    """

struct AddressBuiltinNameTests {
    @Test(arguments: [
        "func ptr(to x: &Int) -> Int { x }",
        "func ptr(to x: &Int, by n: Int) -> Int { x + n }",
    ])
    func `a function the file names 'ptr' hides the prelude's, and needs no 'unsafe'`(declaration: String) {
        let call = declaration.contains("by") ? "ptr(to: x, by: 1)" : "ptr(to: x)"
        #expect(errors(mainSource("let x = 1\nprint(\(call))") + "\n" + declaration) == [])
    }

    @Test func `'ptr' isn't a value, and takes one argument`() {
        let (codes, covered) = codesAndCoverage(inMain: "let f = ptr\nlet x = 1\nlet p = unsafe ptr()\nprint(x)")
        #expect(codes == [
            .functionAsValue(name: "ptr"), .argumentCount(name: "ptr", takes: ArgumentCount(1), passes: 0),
        ])
        #expect(covered == ["ptr", "ptr()"])
    }
}
