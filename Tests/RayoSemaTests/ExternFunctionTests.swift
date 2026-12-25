import Testing
import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSemaTestSupport
import RayoSyntax
import RayoSyntaxTestSupport

/// A program whose `main` runs `body`, after `declarations`.
private func program(_ declarations: String, main body: String = "") -> String {
    "\(declarations)\nfunc main() {\n\(body)\n}"
}

/// A prelude that declares C's `abs`, as std's declares its C functions, and a `print` of an Int.
private let cAbs = parseSource("""
    extern(c) func abs(_ x: CInt) -> CInt
    func print(_ x: Int) {}
    """).file

/// `cAbs`, with a function that calls its `abs`.
private let cAbsWithCaller = parseSource("""
    extern(c) func abs(_ x: CInt) -> CInt
    func print(_ x: Int) {}
    func magnitude(_ x: CInt) -> CInt { unsafe abs(x) }
    """).file

struct ExternFunctionTests {
    @Test(arguments: [
        ("static extern(c)", ErrorCode.staticOutsideType),
        ("extern(c) static", .staticOutsideType),
        ("mutating extern(c)", .methodModifierOutsideType(modifier: "mutating")),
        ("extern(c) consuming", .methodModifierOutsideType(modifier: "consuming")),
    ])
    func `external functions reject member modifiers in either order`(_ modifiers: String, _ error: ErrorCode) {
        #expect(errors(program("\(modifiers) func f()")) == [error])
    }

    @Test(arguments: [
        ("extern(c) func abs(_ x: CInt) -> CInt", "print(Int(unsafe abs(-7)))"),
        (
            "extern(c) func strlen(_ s: *CChar) -> UInt",
            "let s: [1 of CChar] = [0]\nprint(unsafe strlen(ptr(to: s[0])))",
        ),
        ("extern(c) func exit(_ status: CInt)", "unsafe exit(0)"),
        ("extern(c) func f(_ a: Int8, _ b: UInt16, _ c: Int64, _ d: UInt, _ e: Bool) -> Bool", ""),
        ("extern(c) func f(_ p: **[4 of Int32]) -> *Int", ""),
    ])
    func `an 'extern(c)' function takes and returns integers, Bools and pointers, or returns nothing`(
        declaration: String, body: String,
    ) {
        #expect(errors(program(declaration, main: body)) == [])
    }

    @Test func `a call of an 'extern(c)' function outside 'unsafe' is an error that names 'unsafe'`() {
        let source = program("extern(c) func abs(_ x: CInt) -> CInt", main: "print(Int(abs(-7)))")
        #expect(diagnostics(source).map(\.description) == [
            "3:11: error[E0403]: 'abs(_:)' needs 'unsafe'; write 'unsafe' before it, or put it in an 'unsafe' block",
        ])
    }

    @Test func `an error names an 'extern(c)' function by its labels`() {
        let source = program("extern(c) func memset(into p: *UInt8, _ value: CInt, count: UInt) -> *UInt8", main: """
            var a: [2 of UInt8] = [1, 2]
            _ = memset(into: unsafe ptr(to: mutable a[0]), 0, count: 2)
            """)
        #expect(errors(source) == [.needsUnsafe(operation: "memset(into:_:count:)")])
    }

    @Test func `a call of an 'extern(c)' function follows the declaration's labels`() {
        let declaration = "extern(c) func labs(value x: CLong) -> CLong"
        #expect(errors(program(declaration, main: "print(Int(unsafe labs(value: -3)))")) == [])
        #expect(errors(program(declaration, main: "print(Int(unsafe labs(-3)))")) == [
            .argumentLabel(expected: .label("value"), found: .none),
        ])
    }

    @Test(arguments: [
        ("struct P(var x: Int)\nextern(c) func f(_ p: P)", "P"),
        ("extern(c) func f(_ a: [4 of CInt])", "[4 of CInt]"),
        ("extern(c) func f(_ x: &CInt)", "&CInt"),
        ("extern(c) func f(_ x: mutable &Int)", "mutable &Int"),
        ("struct P(var x: Int)\nextern(c) func f() -> P", "P"),
        ("extern(c) func f() -> [2 of Bool]", "[2 of Bool]"),
        ("extern(c) func f(_ x: Float)", "Float"),
        ("extern(c) func f() -> Double", "Double"),
    ])
    func `a parameter or result of a type that no C function is given yet is an error that names the type`(
        declaration: String, type: String,
    ) {
        let reported = diagnostics(program(declaration))
        #expect(reported.map(\.code) == [.unsupportedCType(type: .named(type))])
        #expect(reported.map(\.code.message) == [
            "an 'extern(c)' function takes and returns integers, Bools and pointers, not \(type)",
        ])
    }

    @Test func `an 'extern(c)' function can't name a type that nothing declares`() {
        #expect(errors(program("extern(c) func f(_ x: Half) -> Half")) == [
            .notAType(name: "Half"), .notAType(name: "Half"),
        ])
    }

    @Test func `a call of an 'extern(c)' function whose declaration failed reports nothing more`() {
        let source = program("extern(c) func f(_ a: [2 of Int]) -> CInt", main: "print(Int(unsafe f([1, 2])))")
        #expect(errors(source) == [.unsupportedCType(type: "[2 of Int]")])
    }

    @Test func `an 'extern' function in any language but C is an error that names the language`() {
        let reported = diagnostics(program("extern(d) func f()", main: "unsafe f()"))
        #expect(reported.map(\.description) == [
            "1:8: error[E0407]: 'd' isn't a language Rayo calls; write 'extern(c)' for a C function",
        ])
    }

    @Test func `an 'extern(c)' function may take any C name, since no Rayo function's symbol is one`() {
        let source = program("extern(c) func _Y4mainF1fE() -> Int\nfunc f() -> Int { 1 }",
                             main: "_ = unsafe _Y4mainF1fE()\n_ = f()")
        #expect(diagnostics(source).map(\.description) == [])
    }

    @Test func `an 'extern' function in another language takes no C symbol from a C function of its name`() {
        let reported = diagnostics(program("extern(d) func f()\nextern(c) func f()", main: "unsafe f()"))
        #expect(reported.map(\.description) == [
            "1:8: error[E0407]: 'd' isn't a language Rayo calls; write 'extern(c)' for a C function",
        ])
    }

    @Test func `a program may declare a C function that std's prelude declares, with the same types`() {
        // The program's `abs` takes the calls of the program, and std's those of std.
        let source = program("extern(c) func abs(_ n: Int32) -> Int32", main: "print(Int(unsafe abs(-7)))")
        #expect(diagnostics(source, besidePrelude: cAbs).isEmpty)
    }

    // A CLongLong is 64 bits and a CInt 32 on every target, so the two differ wherever the program is checked for.
    @Test(arguments: CIntegerAliasTests.targets)
    func `a program's 'extern(c)' function of a C name std's prelude declares, with other types, is an error`(
        target: Target,
    ) {
        let source = program("extern(c) func abs(_ n: CLongLong) -> CLongLong")
        #expect(diagnostics(source, besidePrelude: cAbs, for: target).map(\.description) == [
            "1:16: error[E0412]: 'abs' is a C function std declares as 'abs(_: CInt) -> CInt'; "
                + "declare it with those types",
        ])
    }

    // The checked program declares the C symbol once, by the C function that wasn't rejected, which `main` reaches. A
    // call of the rejected function taints the body it lies in. Where the kept function is std's, `main` reaches it
    // through `magnitude`, and calls the rejected one through `f`, so only `f`'s body is tainted. `f` writes its
    // result, so `main` still knows the type of its call, and keeps its body.
    @Test(arguments: [
        (cAbsWithCaller, "extern(c) func abs(_ n: CLongLong) -> CLongLong\nfunc f() -> CInt { unsafe abs(-7) }",
         "print(Int(f()))\nprint(Int(magnitude(-7)))", "std.abs(_: Int32)"),
        (standInPrelude, "extern(c) func abs(_ x: CInt) -> CInt\nextern(c) func abs(_ x: CLongLong) -> CLongLong",
         "print(Int(unsafe abs(-7)))", "main.abs(_: Int32)"),
    ], CIntegerAliasTests.targets)
    func `a C function rejected for a C symbol another declares fails, and its calls report nothing more`(
        rejection: (prelude: ParsedFile, declarations: String, main: String, kept: String), target: Target,
    ) {
        let (prelude, declarations, main, kept) = rejection
        let source = parseSource(program(declarations, main: main)).file
        let checked = Checker.check(.init([source]), seeing: .init([prelude], named: .std), for: target)
        #expect(checked.diagnostics.count == 1)
        let executable = checked.module.withoutUnreachedFunctions()
        let declared = executable.functions.ids.map { executable.functions[$0] }
        let cFunctions = declared.filter { if case .external = $0.kind { true } else { false } }
        #expect(cFunctions.map(\.qualifiedName) == [kept])
    }

    @Test func `a reference among a C function's parameters is its one error, beside std's of the C name`() {
        let source = program("extern(c) func abs(_ x: &CInt) -> CInt")
        #expect(diagnostics(source, besidePrelude: cAbs).map(\.code) == [.unsupportedCType(type: .named("&CInt"))])
    }

    @Test func `two 'extern(c)' functions of one name are an error, since both would be one C symbol`() {
        let source = program("extern(c) func abs(_ x: CInt) -> CInt\nextern(c) func abs(_ x: CLong) -> CLong")
        #expect(diagnostics(source).map(\.description) == [
            "2:16: error[E0409]: 'abs' is already declared as an 'extern(c)' function, and two would be one C symbol",
        ])
    }

    @Test func `an 'extern(c)' function and a Rayo function may share a name, as overloads do`() {
        let source = program("extern(c) func abs(_ x: CInt) -> CInt\nfunc abs(_ x: Int) -> Int { x }",
                             main: "let n: Int = -1\nprint(abs(n))\nprint(Int(unsafe abs(CInt(-1))))")
        #expect(errors(source) == [])
    }

    @Test(arguments: [
        ("extern(c) func f(_ x: Int = 1)", ErrorCode.defaultArgument),
        ("extern(c) func f(_ x: Void)", .voidParameter(name: "x", type: "Void")),
        ("struct f\nextern(c) func f()", .alreadyDeclared(name: "f")),
        ("extern(c) func f(_ x: Nope)", .notAType(name: "Nope")),
    ])
    func `an 'extern(c)' function's parameters and name are checked as a Rayo function's are`(
        declaration: String, expected: ErrorCode,
    ) {
        #expect(errors(program(declaration)) == [expected])
    }
}
