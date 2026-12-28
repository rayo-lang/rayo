import Testing
import RayoCompiler
import RayoDiagnostics
import RayoSyntax

/// Shapes code nests in, each written `levels` levels deep, as the statements of `main` after its locals.
private enum Shape: CaseIterable {
    /// `0 + 1 + 1 + …`, which the parser builds in a loop, and whose first `+` is the innermost.
    case sum
    /// `((…(1)…))`, which the parser alone recurses into, since the checked program keeps no parentheses.
    case parentheses
    /// `!!…!true`, a prefix operator on a prefix operator.
    case negations
    /// `f(x: f(x: …1…))`, a call whose argument is a call.
    case calls
    /// `xs[xs[…[0]…]]`, an element whose index is an element.
    case elements
    /// `unsafe p[p[…p[0]…]]`, an element at a pointer whose index is an element at it, which takes the most stack.
    case pointerElements
    /// `f(x: …if b { f(x: …1…) } else { 0 }…)`: calls around an `if`, and calls in the block whose value it gives,
    /// each about half the levels.
    case callsInIf
    /// `if b { if b { …0… } else { 0 } } else { 0 }`: an `if` that is the value of the block around it, in turn.
    case ifValues
    /// `if b {} else if b {} … else {}`, whose each `else if` arm lies a block deeper than the arm before it.
    case elseIfChain
    /// `if b { if b { … } }`, an `if` statement in the block of the `if` around it.
    case ifStatements
    /// `while b { while b { … } }`, a loop in a loop's body.
    case loops
    /// `while b { … _ = f(x: f(x: …1…)) … }`: loops, and calls in the innermost body, each about half the levels.
    case callsInLoops
    /// `unsafe unsafe …true`, an `unsafe` before an `unsafe`.
    case unsafeOperands
    /// `unsafe { unsafe { …0… } }`: an `unsafe` block that is the value of the block around it, in turn.
    case unsafeValues
    /// `unsafe { unsafe { … } }`, an `unsafe` block statement in the block around it.
    case unsafeStatements
    /// `if b { if b { 0 } else { 0 } + 1 + 1 … } else { 0 }`: a sum that starts a statement with an `if`.
    case sumAfterIf
    /// `unsafe { unsafe { 0 } + 1 + 1 … }`: a sum that starts a statement with an `unsafe` block.
    case sumAfterUnsafe

    func code(levels: Int) -> String {
        switch self {
        case .sum,
            .parentheses,
            .negations,
            .calls,
            .elements,
            .callsInIf,
            .ifValues,
            .unsafeOperands,
            .unsafeValues,
            .sumAfterIf,
            .sumAfterUnsafe:
            valueBinding + expression(levels: levels) + "\n    print(value)"
        case .pointerElements:
            "let n: UInt = 0\n    let p = unsafe ptr(to: n)\n    let value = unsafe "
                + String(repeating: "p[", count: levels - 1) + "0" + String(repeating: "]", count: levels - 1)
                + "\n    print(value)"
        case .elseIfChain: "if b {}" + String(repeating: " else if b {}", count: levels - 1) + " else {}"
        case .ifStatements: String(repeating: "if b { ", count: levels) + String(repeating: "}", count: levels)
        case .loops: String(repeating: "while b { ", count: levels) + String(repeating: "}", count: levels)
        case .unsafeStatements:
            String(repeating: "unsafe { ", count: levels) + String(repeating: "}", count: levels)
        case .callsInLoops:
            String(repeating: "while b { ", count: levels / 2) + "_ = "
                + Shape.calls.expression(levels: levels - levels / 2) + String(repeating: " }", count: levels / 2)
        }
    }

    /// The expression the shape binds to `value`, for a shape that nests as an expression.
    private func expression(levels: Int) -> String {
        switch self {
        case .sum: "0" + String(repeating: " + 1", count: levels)
        case .parentheses: String(repeating: "(", count: levels) + "1" + String(repeating: ")", count: levels)
        case .negations: String(repeating: "!", count: levels) + "true"
        case .unsafeOperands: String(repeating: "unsafe ", count: levels) + "true"
        case .calls: String(repeating: "f(x: ", count: levels) + "1" + String(repeating: ")", count: levels)
        case .elements: String(repeating: "xs[", count: levels) + "0" + String(repeating: "]", count: levels)
        // The `if` is a level, and so is the block that gives its value.
        case .callsInIf:
            String(repeating: "f(x: ", count: levels / 2) + "if b { "
                + Shape.calls.expression(levels: levels - levels / 2 - 2) + " } else { 0 }"
                + String(repeating: ")", count: levels / 2)
        // The outermost `if` is a level, and each `if`'s block another.
        case .ifValues:
            String(repeating: "if b { ", count: levels - 1) + "0"
                + String(repeating: " } else { 0 }", count: levels - 1)
        // The outermost `unsafe` is a level, and each block another.
        case .unsafeValues:
            String(repeating: "unsafe { ", count: levels - 1) + "0" + String(repeating: " }", count: levels - 1)
        // Each `if` or `unsafe` is a level, and so is its block.
        case .sumAfterIf:
            "if b { if b { 0 } else { 0 }" + String(repeating: " + 1", count: levels - 4) + " } else { 0 }"
        case .sumAfterUnsafe:
            "unsafe { unsafe { 0 }" + String(repeating: " + 1", count: levels - 4) + " }"
        case .pointerElements,
            .elseIfChain,
            .ifStatements,
            .loops,
            .callsInLoops,
            .unsafeStatements:
            preconditionFailure("the shape nests as statements")
        }
    }
}

/// What a shape that nests as an expression writes before it.
private let valueBinding = "let value = "

/// The file up to the code that nests, which lies in `main`'s body, so it nests only as deep as it is written.
private let programUpToCode = """
    func f(x: Int) -> Int { x }
    func main() {
        let xs: [1 of UInt] = [0]
        let b = true

    """ + "    "

/// A program whose `main` runs `code`, followed by the declarations in `after`.
private func program(_ code: String, then after: String = "") -> String {
    programUpToCode + code + "\n    if b { print(xs[0]) }\n}\n" + after
}

/// Compiles the source in memory and discards any object code.
private func run(_ output: CompilerInvocation.Output, on source: String) -> CompilerResult {
    let invocation = CompilerInvocation(path: "main.rayo", output: output)
    var files = InMemoryFileSystem(["main.rayo": Array(source.utf8)])
    return Compiler.run(invocation, files: &files)
}

/// The outputs tested for every shape at the nesting limit.
private let everyOutput: [CompilerInvocation.Output] = [
    .check, .dump(.checked), .dump(.ir),
    .objectFile(path: "main.o", build: .debug), .objectFile(path: "main.o", build: .release),
]

private let expressionLimit = NestingKind.expression.maximumDepth
private let pastTheLimit = expressionLimit + 1

/// Each shape, written a level past the limit, and its code up to the part that passes the limit. That part is, for a
/// sum, the sum itself; for parentheses, what the innermost pair holds; for calls, the innermost argument; and for a
/// shape that nests blocks, the `{` of the block that passes it.
private let codeBeforeTooDeep = [
    (Shape.sum, valueBinding),
    (.parentheses, valueBinding + String(repeating: "(", count: pastTheLimit)),
    (
        .callsInIf,
        valueBinding + String(repeating: "f(x: ", count: pastTheLimit / 2) + "if b { "
            + String(repeating: "f(x: ", count: pastTheLimit - pastTheLimit / 2 - 2),
    ),
    (
        .callsInLoops,
        String(repeating: "while b { ", count: pastTheLimit / 2) + "_ = "
            + String(repeating: "f(x: ", count: pastTheLimit - pastTheLimit / 2),
    ),
    (.ifValues, valueBinding + String(repeating: "if b { ", count: expressionLimit - 1) + "if b "),
    (.elseIfChain, "if b {}" + String(repeating: " else if b {}", count: expressionLimit - 1) + " else if b "),
    (.ifStatements, String(repeating: "if b { ", count: expressionLimit) + "if b "),
    (.loops, String(repeating: "while b { ", count: expressionLimit) + "while b "),
    (.unsafeValues, valueBinding + String(repeating: "unsafe { ", count: expressionLimit - 1) + "unsafe "),
    (.unsafeStatements, String(repeating: "unsafe { ", count: expressionLimit) + "unsafe "),
    (.sumAfterIf, valueBinding + "if b { "),
    (.sumAfterUnsafe, valueBinding + "unsafe { "),
]

struct NestingDepthTests {
    @Test(arguments: Shape.allCases, everyOutput)
    private func `every stage takes code as deep as the limit`(shape: Shape, output: CompilerInvocation.Output) {
        let result = run(output, on: program(shape.code(levels: expressionLimit)))
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: codeBeforeTooDeep)
    private func `code a level past the limit is reported once, at the part that passes it`(
        shape: Shape, codeBefore: String,
    ) {
        let source = program(shape.code(levels: pastTheLimit))
        let diagnostics = run(.check, on: source).diagnostics
        #expect(diagnostics.map(\.code) == [.nestingTooDeep(limit: expressionLimit)])
        #expect(diagnostics.first?.range?.start.offset == (programUpToCode + codeBefore).utf8.count)
    }

    @Test func `the error names the limit, which is 1,000 levels`() {
        let diagnostics = run(.check, on: program(Shape.loops.code(levels: 1_001))).diagnostics
        #expect(diagnostics.map(\.code.message) == ["the code nests more than 1000 levels deep"])
    }

    @Test(arguments: Shape.allCases, [pastTheLimit, 2 * expressionLimit])
    private func `code past the limit fails alone, and the compile goes on after it`(shape: Shape, levels: Int) {
        let source = program(shape.code(levels: levels), then: "func g() { copy }\n")
        let diagnostics = run(.check, on: source).diagnostics
        #expect(diagnostics.map(\.code) == [
            .nestingTooDeep(limit: expressionLimit), .missingCopiedName(found: .token("}")),
        ])
    }

    @Test(arguments: [pastTheLimit, 2 * expressionLimit])
    private func `a file's 'static if's past the limit are reported once, and the compile goes on after them`(
        levels: Int,
    ) {
        // A condition without levels of its own fits wherever its block does.
        let nested = String(repeating: "static if true { ", count: levels) + String(repeating: "}", count: levels)
        let chain = "static if true {}" + String(repeating: " else static if true {}", count: levels)
        let expected = [
            ErrorCode.nestingTooDeep(limit: expressionLimit), .missingCopiedName(found: .token("}")),
        ]

        // The outermost of the nested ones parses, so its condition is reported too.
        for (staticIfs, errors) in [(nested, [.unsupportedStaticCondition] + expected), (chain, expected)] {
            let diagnostics = run(.check, on: staticIfs + "\nfunc main() {}\nfunc g() { copy }\n").diagnostics
            #expect(diagnostics.map(\.code) == errors)
        }
    }
}

/// `count` functions without a written result, each of whose bodies adds `terms` ones to a call of the next, and the
/// last's to 1. The body of each is checked for the result of the one before, so its code nests in the other's.
private func functionsGivingResults(count: Int, terms: Int) -> [String] {
    (0..<count).map { index in
        let next = index == count - 1 ? "1" : "f\(index + 1)()"
        return "func f\(index)() { \(next)" + String(repeating: " + 1", count: terms) + " }\n"
    }
}

struct InferredResultNestingTests {
    // Each body is a level around its sum and its call, but the last, which calls nothing. `main` adds three.
    @Test(arguments: [(count: 499, terms: 0), (200, 2), (3, 300)], [false, true])
    private func `bodies that give one another's results count together, and fit within the limit`(
        shape: (count: Int, terms: Int),
        calledFirst: Bool,
    ) {
        // Declare each function after the one that calls it, or before.
        let functions = functionsGivingResults(count: shape.count, terms: shape.terms)
        let source = (calledFirst ? functions.reversed() : functions).joined() + "func main() { print(f0()) }\n"
        let result = run(.objectFile(path: "main.o", build: .debug), on: source)
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: [(count: 500, terms: 0), (300, 2), (4, 300)], [false, true])
    private func `bodies that together nest past the limit are an error at the call that passes it`(
        shape: (count: Int, terms: Int),
        calledFirst: Bool,
    ) {
        // Whichever order the functions come in, the same programs fail.
        let functions = functionsGivingResults(count: shape.count, terms: shape.terms)
        let source = (calledFirst ? functions.reversed() : functions).joined() + "func main() { print(f0()) }\n"
        let diagnostics = run(.check, on: source).diagnostics

        // The error names the function whose result type to write, at a call of it.
        let start = diagnostics.first?.range?.start.offset ?? 0
        let called = Array(source.utf8).dropFirst(start).prefix { $0 != UInt8(ascii: ")") }
        let signature = String(decoding: called, as: UTF8.self) + ")"
        #expect(diagnostics.map(\.code) == [.resultTooDeep(signature: signature, limit: expressionLimit)])
    }

    @Test func `the error says to write the result type`() {
        let code = ErrorCode.resultTooDeep(signature: "f()", limit: 1_000)
        let message = "finding the result type of 'f()' nests more than 1000 levels deep; write it after '->'"
        #expect(code.message == message)
    }

    @Test func `a function with a written result starts a count of its own`() {
        let functions = (0..<1_000).map { "func f\($0)() -> Int { f\($0 + 1)() }\n" }.joined()
        let result = run(.check, on: functions + "func f1000() { 1 }\nfunc main() { print(f0()) }\n")
        #expect(result.exitCode == 0, "\(result.errors)")
    }
}

/// How many levels deep structs and enums may hold one another.
private let containmentLimit = NestingKind.containmentLimit

/// Declarations of a type that holds a type that holds another, and so on. Each case gives the declaration of a type
/// that holds the one named before it.
private enum Holder: CaseIterable {
    case structs
    case enums
    /// Each struct holds the one before in arrays as deep as arrays may nest.
    case structsOfArrays

    /// The declarations of `count` types, `T0` to the last, each but the first holding the one before.
    func declarations(count: Int) -> [String] {
        (0..<count).map { index in
            let held = index == 0 ? "Int" : "T\(index - 1)"
            return switch self {
            case .structs:
                "struct T\(index)(var held: \(held))\n"
            case .enums:
                "enum T\(index) { case holds(\(held)) }\n"
            case .structsOfArrays:
                "struct T\(index)(var held: \(nestedArrayType(levels: typeLimit, around: held)))\n"
            }
        }
    }
}

struct ContainmentNestingTests {
    @Test(arguments: Holder.allCases, everyOutput)
    private func `every stage takes types that hold one another as deep as the limit`(
        holder: Holder,
        output: CompilerInvocation.Output,
    ) {
        let last = "T\(containmentLimit - 1)"
        let use = "func f(held: \(last)) -> \(last) { consume held }\nfunc main() {}\n"
        let result = run(output, on: holder.declarations(count: containmentLimit).joined() + use)
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: Holder.allCases, [false, true])
    private func `types that hold one another past the limit are reported once, at the type that passes it`(
        holder: Holder,
        heldFirst: Bool,
    ) {
        // More types hold the one that passes the limit, and fail with it.
        let types = holder.declarations(count: containmentLimit + 10)
        let source = (heldFirst ? types : types.reversed()).joined() + "func main() {}\n"
        let diagnostics = run(.check, on: source).diagnostics
        let name = "T\(containmentLimit)"
        #expect(diagnostics.map(\.code) == [.holdsTooDeep(name: name, limit: containmentLimit)])

        // The error is at the type's own name.
        let start = diagnostics.first?.range?.start.offset ?? 0
        #expect(String(decoding: Array(source.utf8).dropFirst(start).prefix(name.utf8.count), as: UTF8.self) == name)
    }

    @Test func `a pointer to a type adds no level to the type that holds it`() {
        let types = (0..<2 * containmentLimit).map { "struct T\($0)(var next: *T\($0 + 1))\n" }.joined()
        let result = run(.check, on: types + "struct T\(2 * containmentLimit)()\nfunc main() {}\n")
        #expect(result.exitCode == 0, "\(result.errors)")
    }
}

/// How many levels deep struct bodies may nest.
private let typeBodyLimit = NestingKind.typeBody.maximumDepth

/// The text that opens a struct and its body.
private let structOpening = "struct S { "

/// A file of structs whose bodies nest `levels` levels deep, each the only member of the one around it, then `main`
/// and the declarations in `after`.
private func nestedStructs(levels: Int, then after: String = "") -> String {
    let structs = String(repeating: structOpening, count: levels) + String(repeating: "}", count: levels)
    return structs + "\nfunc main() {}\n" + after
}

struct StructBodyNestingTests {
    @Test func `struct bodies as deep as the limit report only that a struct's body can't hold declarations`() {
        let diagnostics = run(.check, on: nestedStructs(levels: typeBodyLimit)).diagnostics
        #expect(diagnostics.map(\.code) == [.unsupportedMember])
    }

    @Test func `a struct body a level past the limit is reported once, at its brace`() {
        let diagnostics = run(.check, on: nestedStructs(levels: typeBodyLimit + 1)).diagnostics
        let codeBefore = String(repeating: structOpening, count: typeBodyLimit) + "struct S "
        #expect(diagnostics.map(\.code) == [.unsupportedMember, .nestingTooDeep(limit: typeBodyLimit)])
        #expect(diagnostics.last?.range?.start.offset == codeBefore.utf8.count)
    }

    @Test func `the error names the limit, which is 64 levels`() {
        let diagnostics = run(.check, on: nestedStructs(levels: 65)).diagnostics
        #expect(diagnostics.last?.code.message == "the code nests more than 64 levels deep")
    }

    @Test(arguments: [typeBodyLimit + 1, 1_000])
    private func `struct bodies past the limit fail alone, and the compile goes on after them`(levels: Int) {
        let diagnostics = run(.check, on: nestedStructs(levels: levels, then: "func g() { copy }\n")).diagnostics
        #expect(diagnostics.map(\.code) == [
            .unsupportedMember, .nestingTooDeep(limit: typeBodyLimit), .missingCopiedName(found: .token("}")),
        ])
    }
}

/// How many levels deep arrays and pointers may nest in a type.
private let typeLimit = NestingKind.type.maximumDepth

/// The text that opens an array type of one element.
private let arrayTypeOpening = "[1 of "

/// `[1 of [1 of … Int …]]`, array types nested `levels` levels deep around `element`.
private func nestedArrayType(levels: Int, around element: String = "Int") -> String {
    String(repeating: arrayTypeOpening, count: levels) + element + String(repeating: "]", count: levels)
}

/// The file up to the type of `main`'s local.
private let programUpToArrayType = "func main() {\n    let xs: "

/// `[[…leaf…]]`, array literals nested `levels` levels deep around `leaf`.
private func nestedArrayLiteral(levels: Int, around leaf: String = "0") -> String {
    String(repeating: "[", count: levels) + leaf + String(repeating: "]", count: levels)
}

/// A program whose `main` binds a local whose type nests array types `levels` levels deep, followed by the
/// declarations in `after`. The local is consumed whole, since indexing down to its Int would nest as deep as its type.
private func nestedArray(levels: Int, then after: String = "") -> String {
    let value = nestedArrayLiteral(levels: levels)
    return programUpToArrayType + nestedArrayType(levels: levels) + " = " + value + "\n    _ = consume xs\n}\n" + after
}

/// Each place a type is written, as the code before a type there and the code after it to the end of the file.
private let typePlaces = [
    (programUpToArrayType, " = 0\n}\n"),
    ("func f(xs: ", ") {}\nfunc main() {}\n"),
    ("func f() -> ", " {}\nfunc main() {}\n"),
    ("struct S(var xs: ", ")\nfunc main() {}\n"),
]

struct ArrayTypeNestingTests {
    @Test(arguments: everyOutput)
    private func `every stage takes an array type as deep as the limit`(output: CompilerInvocation.Output) {
        let result = run(output, on: nestedArray(levels: typeLimit))
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: typePlaces)
    private func `an array type a level past the limit is reported once, at its bracket, wherever it is written`(
        before: String, after: String,
    ) {
        let diagnostics = run(.check, on: before + nestedArrayType(levels: typeLimit + 1) + after).diagnostics
        let codeBefore = before + String(repeating: arrayTypeOpening, count: typeLimit)
        #expect(diagnostics.map(\.code) == [.nestingTooDeep(limit: typeLimit)])
        #expect(diagnostics.first?.range?.start.offset == codeBefore.utf8.count)
    }

    @Test func `the error names the limit, which is 64 levels`() {
        let diagnostics = run(.check, on: nestedArray(levels: 65)).diagnostics
        #expect(diagnostics.map(\.code.message) == ["the code nests more than 64 levels deep"])
    }

    @Test(arguments: [typeLimit + 1, 1_000])
    private func `an array type past the limit fails alone, and the compile goes on after it`(levels: Int) {
        let diagnostics = run(.check, on: nestedArray(levels: levels, then: "func g() { copy }\n")).diagnostics
        #expect(diagnostics.map(\.code) == [
            .nestingTooDeep(limit: typeLimit), .missingCopiedName(found: .token("}")),
        ])
    }
}

/// Types whose pointers nest a level past the limit, each as the text before the `*` that passes it and the text
/// after that `*`.
private let pointerTypesPastTheLimit = [
    (String(repeating: "*", count: typeLimit), "Int"),
    ("*[1 of " + String(repeating: "*", count: typeLimit - 2), "Int]"),
]

struct PointerTypeNestingTests {
    @Test(arguments: everyOutput)
    private func `every stage takes a pointer type as deep as the limit`(output: CompilerInvocation.Output) {
        let type = String(repeating: "*", count: typeLimit) + "Int"
        let result = run(output, on: "func f(p: \(type)) -> \(type) { p }\nfunc main() {}\n")
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: typePlaces, pointerTypesPastTheLimit)
    private func `a pointer type a level past the limit is reported once, at its star, wherever it is written`(
        place: (before: String, after: String),
        type: (before: String, after: String),
    ) {
        // Write the type in its place.
        let codeBefore = place.before + type.before
        let diagnostics = run(.check, on: codeBefore + "*" + type.after + place.after).diagnostics

        // The error is where the limit is passed.
        #expect(diagnostics.map(\.code) == [.nestingTooDeep(limit: typeLimit)])
        #expect(diagnostics.first?.range?.start.offset == codeBefore.utf8.count)
    }

    @Test func `the error names the limit, which is 64 levels`() {
        let type = String(repeating: "*", count: 65) + "Int"
        let diagnostics = run(.check, on: "func f(p: \(type)) {}\nfunc main() {}\n").diagnostics
        #expect(diagnostics.map(\.code.message) == ["the code nests more than 64 levels deep"])
    }

    @Test(arguments: [typeLimit + 1, 1_000])
    private func `a pointer type past the limit fails alone, and the compile goes on after it`(levels: Int) {
        let type = String(repeating: "*", count: levels) + "Int"
        let source = "func f(p: \(type)) {}\nfunc main() {}\nfunc g() { copy }\n"
        let diagnostics = run(.check, on: source).diagnostics
        #expect(diagnostics.map(\.code) == [
            .nestingTooDeep(limit: typeLimit),
            .missingCopiedName(found: .token("}")),
        ])
    }
}

/// A program whose `main` takes the address of a local, then of the local that holds that address, and so on, `levels`
/// times, so the last local's type nests that many pointers.
private func addressesOfAddresses(levels: Int) -> String {
    let addresses = (1...levels).map { "    let p\($0) = unsafe ptr(to: p\($0 - 1))\n" }.joined()
    return "func main() {\n    let p0 = 1\n" + addresses + "    _ = p\(levels)\n}\n"
}

struct InferredPointerNestingTests {
    @Test(arguments: everyOutput)
    private func `every stage takes a pointer as deep as the limit with no type written`(
        output: CompilerInvocation.Output,
    ) {
        let result = run(output, on: addressesOfAddresses(levels: typeLimit))
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test func `an address whose type would nest past the limit is reported once, at the call that takes it`() {
        let source = addressesOfAddresses(levels: typeLimit + 1)
        let diagnostics = run(.check, on: source).diagnostics
        #expect(diagnostics.map(\.code) == [.addressTooDeep(limit: typeLimit)])

        // The last address is the one that passes the limit.
        let start = diagnostics.first?.range?.start.offset ?? 0
        let call = "ptr(to: p\(typeLimit))"
        #expect(String(decoding: Array(source.utf8).dropFirst(start).prefix(call.utf8.count), as: UTF8.self) == call)
    }

    @Test func `an address in an array literal counts both the pointer and the array`() {
        let source = nestedArrayLiteral(levels: typeLimit, around: "unsafe ptr(to: x)")
        let diagnostics = run(.check, on: "func main() {\n    let x = 1\n    _ = \(source)\n}\n").diagnostics
        #expect(diagnostics.map(\.code) == [.nestingTooDeep(limit: typeLimit)])
    }
}

/// The file up to the statements of `main`.
private let programUpToMainBody = "func main() {\n"

/// The statement that binds `xs`, with no type written, up to its value.
private let untypedBinding = "    let xs = "

/// The statement that binds the condition of an `if`.
private let conditionBinding = "    let b = true\n"

/// A program whose `main` runs `statements`, then binds `xs` to `value` with no type written and consumes it whole,
/// followed by the declarations in `declarations`.
private func programBinding(_ value: String, after statements: String = "", then declarations: String = "") -> String {
    programUpToMainBody + statements + untypedBinding + value + "\n    _ = consume xs\n}\n" + declarations
}

/// A literal as deep as the limit, around an Int.
private let literalAtTheLimit = nestedArrayLiteral(levels: typeLimit)

/// A literal as deep as the limit, around an empty literal.
private let emptyLiteralAtTheLimit = nestedArrayLiteral(levels: typeLimit - 1, around: "[]")

/// Values of `xs` whose outermost literal would take an array type a level past the limit, each after the statements
/// `main` runs before it. The literal holds a literal, around an Int or an empty one; a local whose type is as deep as
/// the limit; or an `if` whose branches are such literals.
private let literalsPastTheLimit = [
    ("", "[" + literalAtTheLimit + "]"),
    ("", "[" + emptyLiteralAtTheLimit + "]"),
    ("    let inner = " + literalAtTheLimit + "\n", "[inner]"),
    (conditionBinding, "[if b { " + literalAtTheLimit + " } else { " + literalAtTheLimit + " }]"),
    (conditionBinding, "[if b { " + emptyLiteralAtTheLimit + " } else { [] }]"),
]

struct ArrayLiteralNestingTests {
    @Test(arguments: everyOutput)
    private func `every stage takes a literal as deep as the limit with no type written`(output: CompilerInvocation.Output) {
        let result = run(output, on: programBinding(literalAtTheLimit))
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: everyOutput)
    private func `a literal takes a parameter's type as deep as the limit`(output: CompilerInvocation.Output) {
        let function = "func f(xs: \(nestedArrayType(levels: typeLimit))) { _ = consume xs }\n"
        let source = function + "func main() {\n    f(xs: \(literalAtTheLimit))\n}\n"
        let result = run(output, on: source)
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: everyOutput)
    private func `a literal no element gives a type takes an annotation's type as deep as the limit`(
        output: CompilerInvocation.Output,
    ) {
        let type = String(repeating: arrayTypeOpening, count: typeLimit - 1) + "[0 of Int]"
            + String(repeating: "]", count: typeLimit - 1)
        let source = programUpToArrayType + type + " = " + emptyLiteralAtTheLimit + "\n    _ = consume xs\n}\n"
        let result = run(output, on: source)
        #expect(result.exitCode == 0, "\(result.errors)")
    }

    @Test(arguments: literalsPastTheLimit)
    private func `a literal whose type would nest past the limit is reported once, at that literal`(
        statements: String, value: String,
    ) {
        let diagnostics = run(.check, on: programBinding(value, after: statements)).diagnostics
        let tooDeep = diagnostics.filter { $0.code == .nestingTooDeep(limit: typeLimit) }
        #expect(tooDeep.count == 1)
        #expect(tooDeep.first?.range?.start.offset == (programUpToMainBody + statements + untypedBinding).utf8.count)
    }

    @Test func `a literal past the limit still reports its elements' own errors`() {
        let value = nestedArrayLiteral(levels: typeLimit + 1, around: "9223372036854775808")
        let diagnostics = run(.check, on: programBinding(value)).diagnostics
        let codeBeforeInt = programUpToMainBody + untypedBinding + String(repeating: "[", count: typeLimit + 1)
        #expect(diagnostics.map(\.code) == [
            .nestingTooDeep(limit: typeLimit), .literalDoesntFit(type: "Int"),
        ])
        #expect(diagnostics.last?.range?.start.offset == codeBeforeInt.utf8.count)
    }

    @Test(arguments: [typeLimit + 1, expressionLimit])
    private func `a literal past the limit fails alone, and the compile goes on after it`(levels: Int) {
        let source = programBinding(nestedArrayLiteral(levels: levels), then: "func g() { _ = [] }\n")
        let diagnostics = run(.check, on: source).diagnostics
        let codeBefore = programUpToMainBody + untypedBinding
            + String(repeating: "[", count: levels - typeLimit - 1)
        #expect(diagnostics.map(\.code) == [.nestingTooDeep(limit: typeLimit), .emptyArrayLiteral])
        #expect(diagnostics.first?.range?.start.offset == codeBefore.utf8.count)
    }
}
