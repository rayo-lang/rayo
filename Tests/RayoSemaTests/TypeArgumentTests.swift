import RayoDiagnostics
import Testing

/// What the bodies below call: functions, a struct, an enum with a case that takes a payload, and a struct that failed.
private let declarations = """

    func one(_ n: Int) {}
    func many(_ n: Int) {}
    func many(_ b: Bool) {}
    func take(_ e: E) {}
    func take(_ b: Bool) {}
    struct S(var a: Int) {
        func hit(_ n: Int) {}
        static func make(_ n: Int) -> S { S(a: n) }
    }
    enum E { case on(Int), off }
    struct Broken(var x: Nope)
    """

/// The errors of a `main` that declares `x` and runs `statement`, but for the one in `Broken`.
private func errors(of statement: borrowing String) -> [ErrorCode] {
    let source = "func main() { let x = 1; print(x); \(copy statement) }" + declarations
    return errors(source).filter { $0 != .notAType(name: "Nope") }
}

@Suite("A type given as an argument")
struct TypeArgumentTests {
    @Test(arguments: [
        ("nope(Int.self)", ErrorCode.notDeclared(name: "nope")),
        ("nope(to: (S).self, 1)", .notDeclared(name: "nope")),
        ("nope(Void.self)", .notDeclared(name: "nope")),
        ("x(Int.self)", .notAFunction(name: "x")),
        // A method of a value that failed, and one that the value's type lacks.
        ("nope().hit(Int.self)", .notDeclared(name: "nope")),
        ("_ = unsafe ptr(to: nope).cast(to: Int.self)", .notDeclared(name: "nope")),
        ("S(a: 1).zz(Int.self)", .noSuchMember(type: "S", name: "zz")),
        ("S(a: 1).a(Int.self)", .notAFunction(name: "a")),
        ("x.zz(Int.self)", .noSuchMember(type: "Int", name: "zz")),
        // A member that the type lacks, whether or not the source names the type.
        ("S.zz(Int.self)", .noSuchMember(type: "S", name: "zz")),
        ("let e: E = .zz(Int.self)", .noSuchMember(type: "E", name: "zz")),
        ("let e = .on(Int.self)", .implicitMemberWithoutType(name: "on")),
        // A case without a payload is no function.
        ("let e = E.off(Int.self)", .calledEmptyCase(name: "off")),
        ("let e: E = .off(Int.self)", .calledEmptyCase(name: "off")),
    ])
    func `a call that reaches no function reports nothing about the type`(
        statement: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        #expect(errors(of: statement) == [copy expected])
    }

    @Test(arguments: ["Broken(Int.self)", "let b: Broken = .make(Int.self)", "Broken.make(Int.self)"])
    func `a call that a failed declaration leaves without a function reports nothing`(statement: borrowing String) {
        #expect(errors(of: statement) == [])
    }

    @Test(arguments: [
        ("size(Int.self)", []),
        ("size(of: Int.self)", []),
        ("Sizes().size(Int.self)", []),
        ("Sizes.make(Int.self)", []),
        ("pair(Int.self, 1)", []),
        // The other parameter takes an Int, as the only overload with its labels does.
        ("pair(1, Int.self)", [ErrorCode.typeAsValue(name: "Int")]),
        ("size(Int.self, 1)", [.typeAsValue(name: "Int")]),
        // The Bool rules out the overload whose parameter isn't known.
        ("mixed(Int.self, true)", [.typeAsValue(name: "Int")]),
    ])
    func `a parameter whose type isn't known reports nothing about the type`(
        statement: borrowing String,
        expected: borrowing [ErrorCode],
    ) {
        let failed = """

            func size(_ t: Nope) {}
            func size(of t: Nope) {}
            func size(of n: Int) {}
            func size(_ n: Int, _ m: Int) {}
            func pair(_ t: Nope, _ n: Int) {}
            func mixed(_ t: Nope, _ n: Int) {}
            func mixed(_ n: Int, _ b: Bool) {}
            func mixed(_ c: Bool, _ b: Bool) {}
            struct Sizes {
                func size(_ t: Nope) {}
                static func make(_ t: Nope) {}
            }
            """
        let source = "func main() { \(copy statement) }" + failed
        #expect(errors(source).filter { $0 != .notAType(name: "Nope") } == copy expected)
    }

    @Test(arguments: [
        ("nope(Missing.self)", [ErrorCode.notDeclared(name: "nope"), .notDeclared(name: "Missing")]),
        ("nope(x.self)", [.notDeclared(name: "nope"), .noSuchField(type: "Int", field: "self")]),
        ("nope(Int)", [.notDeclared(name: "nope"), .typeAsValue(name: "Int")]),
    ])
    func `an argument that is no type written as one keeps its own error where the call reaches no function`(
        statement: borrowing String,
        expected: borrowing [ErrorCode],
    ) {
        #expect(errors(of: statement) == copy expected)
    }

    @Test(arguments: [
        "one(Int.self)",
        "one((Int).self)",
        "many(Int.self)",
        "S(a: Int.self)",
        "S(a: 1).hit(Int.self)",
        "_ = S.make(Int.self)",
        "_ = Int(Int.self)",
        "_ = unsafe ptr(to: Int.self)",
        "_ = unsafe ptr(to: x).advanced(by: Int.self)",
        "let e = E.on(Int.self)",
        "let e: E = .on(Int.self)",
        "take(.on(Int.self))",
        "let a: [2 of Int] = .init(repeating: Int.self)",
    ])
    func `a function that takes a value refuses the type`(statement: borrowing String) {
        #expect(errors(of: statement) == [.typeAsValue(name: "Int")])
    }

    @Test(arguments: [
        ("one(Int.self, 1)", ErrorCode.argumentCount(name: "one", takes: ArgumentCount(1), passes: 2)),
        ("S(a: 1, Int.self)", .argumentNamesNoField(type: "S")),
        ("many(Int.self, nope)", .notDeclared(name: "nope")),
    ])
    func `a function that takes a value refuses the type beside the call's other mistakes`(
        statement: borrowing String,
        other: borrowing ErrorCode,
    ) {
        let reported = errors(of: statement)
        #expect(reported.count == 2)
        #expect(reported.contains(.typeAsValue(name: "Int")))
        #expect(reported.contains(copy other))
    }

    @Test(arguments: [
        ("Int.self, 1", []),
        ("Missing.self, 1", [ErrorCode.notAType(name: "Missing")]),
    ])
    func `a cast that passes too many arguments reports only a name that is no type`(
        arguments: borrowing String,
        expected: borrowing [ErrorCode],
    ) {
        let count = ErrorCode.argumentCount(name: "cast", takes: ArgumentCount(1), passes: 2)
        #expect(errors(of: "_ = unsafe ptr(to: x).cast(to: \(copy arguments))") == [count] + expected)
    }
}
