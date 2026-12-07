import Testing
import RayoDiagnostics
import RayoSema

struct CIntegerAliasTests {
    /// The targets `rayoc` builds for, as CI tests them.
    static let targets: [Target] = [
        Target(platform: .macOS, architecture: .arm64),
        Target(platform: .macOS, architecture: .x86_64),
        Target(platform: .linux, architecture: .x86_64),
        Target(platform: .linux, architecture: .arm64),
        Target(platform: .windows, architecture: .x86_64),
        Target(platform: .windows, architecture: .arm64),
    ]

    // The integer type each of C's aliases is on every target, where all targets agree.
    @Test(arguments: [
        ("CSignedChar", "Int8"), ("CUnsignedChar", "UInt8"), ("CShort", "Int16"), ("CUShort", "UInt16"),
        ("CInt", "Int32"), ("CUInt", "UInt32"), ("CLongLong", "Int64"), ("CULongLong", "UInt64"),
        ("CSize", "UInt"), ("CPtrDiff", "Int"), ("CIntPtr", "Int"), ("CUIntPtr", "UInt"),
    ], targets)
    func `a C alias is the same integer type on every target`(alias: (name: String, type: String), target: Target) {
        #expect(diagnostics(sameType(alias.name, as: alias.type), for: target) == [])
    }

    @Test(arguments: [
        (Target(platform: .macOS, architecture: .arm64), "Int64", "UInt64", "Int8"),
        (Target(platform: .macOS, architecture: .x86_64), "Int64", "UInt64", "Int8"),
        (Target(platform: .linux, architecture: .x86_64), "Int64", "UInt64", "Int8"),
        (Target(platform: .linux, architecture: .arm64), "Int64", "UInt64", "UInt8"),
        (Target(platform: .windows, architecture: .x86_64), "Int32", "UInt32", "Int8"),
        (Target(platform: .windows, architecture: .arm64), "Int32", "UInt32", "Int8"),
    ])
    func `'CLong', 'CULong' and 'CChar' are the integer types of C's 'long', 'unsigned long' and 'char' on the target`(
        target: Target, long: String, unsignedLong: String, char: String,
    ) {
        #expect(diagnostics(sameType("CLong", as: long), for: target) == [])
        #expect(diagnostics(sameType("CULong", as: unsignedLong), for: target) == [])
        #expect(diagnostics(sameType("CChar", as: char), for: target) == [])
    }

    @Test(arguments: [
        (Target(platform: .macOS, architecture: .arm64), false),
        (Target(platform: .macOS, architecture: .x86_64), false),
        (Target(platform: .linux, architecture: .x86_64), false),
        (Target(platform: .linux, architecture: .arm64), false),
        (Target(platform: .windows, architecture: .x86_64), true),
        (Target(platform: .windows, architecture: .arm64), true),
    ])
    func `a CLong is an Int32 only where C's 'long' is 32 bits`(target: Target, isInt32: Bool) {
        let source = mainSource("let long: CLong = 1\nlet y: Int32 = long\nprint(Int(y))")
        let narrowing = ErrorCode.integerDoesntWiden(found: "CLong", expected: "Int32")
        #expect(errors(source, for: target) == (isInt32 ? [] : [narrowing]))
    }

    @Test func `a CSize is a UInt, which converts to a UInt64 only when the program writes the conversion`() {
        #expect(errors(mainSource("let size: CSize = 1\nlet n: UInt = size\nprint(n)")) == [])
        #expect(errorLines(inMain: "let size: CSize = 1\nlet w: UInt64 = size") == [
            "3:17: error[E0299]: a CSize doesn't widen to a UInt64; write 'UInt64(…)' to convert it",
        ])
    }

    @Test func `a C alias converts from another integer, as the type it names does`() {
        #expect(errors(mainSource("let n = 5\nlet c = CInt(n)\nlet d: Int32 = c\nprint(Int(d))")) == [])
    }

    @Test func `an error that names a type the program wrote as a C alias names the alias`() {
        #expect(errorLines(inMain: "let a: CInt = 1\nlet b: Int8 = a\nlet c: *CChar = true") == [
            "3:15: error[E0299]: a CInt doesn't widen to an Int8; write 'Int8(…)' to convert it",
            "4:17: error[E0213]: expected *CChar, found Bool",
        ])
    }

    @Test func `a program's own struct named as a C alias shadows the alias`() {
        let source = mainSource("let a = CInt(value: true)\nlet b: Int32 = a") + "\nstruct CInt(var value: Bool)"
        #expect(diagnostics(source).map(\.description) == ["3:16: error[E0213]: expected Int32, found CInt"])
    }

    @Test func `a function that takes a C alias is the same function as one that takes the type it names`() {
        let source = "func main() {}\nfunc f(_ x: CInt) {}\nfunc f(_ x: Int32) {}"
        #expect(errors(source) == [.functionDeclaredTwice(signature: "f(_: Int32)")])
    }

    @Test func `a C alias names a field's type, an array's element and a pointer's pointee`() {
        let body = """
            let s = S(c: 1, a: [1, 2])
            let b: [2 of Int8] = copy s.a
            let c: Int32 = s.c
            let x: Int32 = 3
            let p: *CInt = unsafe ptr(to: x)
            print(Int(c + Int32(b[0]) + unsafe p.pointee))
            """
        #expect(errors(mainSource(body) + "\nstruct S(var c: CInt, var a: [2 of CSignedChar])") == [])
    }

    /// A program that converts a value of `alias` to `type` and back with no conversion written, which compiles
    /// only where the two are one type.
    private func sameType(_ alias: String, as type: String) -> String {
        mainSource("let a: \(alias) = 5\nlet b: \(type) = a\nlet c: \(alias) = b\nprint(Int(c))")
    }
}
