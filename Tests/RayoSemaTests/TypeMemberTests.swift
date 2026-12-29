import RayoDiagnostics
import Testing

/// An enum with a case that shares a static function's name, and a struct, each with a method.
private let types = """

    enum A {
        case p, q, on(Int)
        static func make() -> A { A.q }
        static func q(_ n: Int) -> A { A.on(n) }
        func look() {}
    }
    struct S(var hp: Int) {
        static func make() -> S { S(hp: 1) }
        func look() {}
    }
    """

@Suite("A member named through its type")
struct TypeMemberTests {
    @Test(arguments: [
        ("let a = A.pp", ErrorCode.noSuchMember(type: "A", name: "pp"), "pp"),
        ("let a = A.make", .functionAsValue(name: "make"), "make"),
        ("A.zz = 3", .noSuchMember(type: "A", name: "zz"), "zz"),
        ("let c: A = .make()", .unsupportedImplicitStaticCall(name: "make", type: "A"), ".make"),
        // The member fails in the same way where it starts a place, is lent, or has a method called on it.
        ("A.make = 3", .assignToFunction(name: "make"), "make"),
        ("A.zz.hp = 3", .noSuchMember(type: "A", name: "zz"), "zz"),
        ("print(&A.zz)", .noSuchMember(type: "A", name: "zz"), "zz"),
        ("A.zz.look()", .noSuchMember(type: "A", name: "zz"), "zz"),
        // A member of a value of the type is reached through one.
        ("let a = S.hp", .fieldThroughType(name: "hp", type: "S"), "hp"),
        ("S.hp()", .fieldThroughType(name: "hp", type: "S"), "hp"),
        ("let a = A.look", .methodThroughType(name: "look", type: "A"), "look"),
        ("let a = S.deinit", .noSuchMember(type: "S", name: "deinit"), "deinit"),
        // The prelude's types have no members but their initializers, which the type's name calls.
        ("let i = Int.zz", .noSuchMember(type: "Int", name: "zz"), "zz"),
        ("let i = Int.zz()", .noSuchMember(type: "Int", name: "zz"), "zz"),
        ("let i = Int.init", .noSuchMember(type: "Int", name: "init"), "init"),
        // `self` after a type's name is the type itself.
        ("let t = (A).self", .typeAsValue(name: "A"), "(A)"),
        ("A.self = 3", .assignToType(name: "A"), "A"),
    ])
    func `an error says what is wrong with the member, not that its type is no value`(
        statement: borrowing String,
        expected: borrowing ErrorCode,
        covered: borrowing String,
    ) {
        // Check the statement in a body.
        let source = "func main() { \(copy statement) }" + types
        let reported = diagnostics(source)

        // The one error covers the member's name.
        #expect(reported.map(\.code) == [copy expected])
        #expect(coveredText(reported, in: source) == [copy covered])
    }

    @Test(arguments: [
        ("pp", ErrorCode.noSuchMember(type: "A", name: "pp")),
        ("make", .functionAsValue(name: "make")),
        ("look", .methodThroughType(name: "look", type: "A")),
        ("deinit", .noSuchMember(type: "A", name: "deinit")),
        ("on", .argumentCount(name: "on", takes: 1, passes: 0)),
    ])
    func `a member gets one error, whether or not its type is written before it`(
        name: borrowing String,
        expected: borrowing ErrorCode,
    ) {
        #expect(diagnostics("func main() { let a: A = A.\(copy name) }" + types).map(\.code) == [copy expected])
        #expect(diagnostics("func main() { let a: A = .\(copy name) }" + types).map(\.code) == [copy expected])
    }

    // `q` names a case without a payload, and a static function that takes an Int.
    @Test(arguments: [
        ("let a: A = .q", []),
        ("let a: A = .q()", [ErrorCode.calledEmptyCase(name: "q")]),
        ("let a: A = .q(1)", [.unsupportedImplicitStaticCall(name: "q", type: "A")]),
    ])
    func `an implicit member names the case that shares its name with a function, unless its call means the function`(
        statement: borrowing String,
        expected: borrowing [ErrorCode],
    ) {
        #expect(diagnostics("func main() { \(copy statement) }" + types).map(\.code) == copy expected)
    }

    @Test func `an unsupported call and a field named through its type say what to write instead`() {
        let source = "func main() { let a: A = .make(); let b = S.hp }" + types
        #expect(diagnostics(source).map(\.description) == [
            "1:26: error[E0456]: calling a static function as '.make' isn't supported yet; write 'A.make'",
            "1:45: error[E0457]: 'hp' is a field of S; name it on a value of the type",
        ])
    }
}
