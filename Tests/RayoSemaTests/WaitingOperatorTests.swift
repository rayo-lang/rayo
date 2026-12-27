import Testing
import RayoDiagnostics

/// The errors, one line each, that `body` reports as `main`'s, with a Bool `c`, a UInt8 `u` and an enum `Turn` to use.
private func errorLines(of body: String) -> [String] {
    let declarations = """
        enum Turn { case left, right }
        func wide(_ n: UInt) -> UInt { copy n }
        func wide(_ n: Int) -> Int { copy n }
        func signed(_ n: UInt8) -> UInt8 { copy n }
        func signed(_ n: Int8) -> Int8 { copy n }
        func whole(_ n: Float) -> Float { copy n }
        func whole(_ n: Int32) -> Int32 { copy n }
        """
    return errorLines(inMain: "let c = true\nlet u: UInt8 = 3\n\(body)", beside: declarations)
}

struct WaitingOperatorTests {
    @Test(arguments: [
        "let x: UInt8 = (if c { 1 } else { 2 }) + 3",
        "let x: UInt8 = 3 * (if c { 1 } else { 2 })",
        "let x: UInt8 = (unsafe 1) + 2",
        "let x: UInt8 = unsafe { let n = 1; _ = n; 1 } + 2",
        "let x: UInt8 = (when Turn.left { .left { 1 } .right { 2 } }) + 3",
        "let x: UInt8 = (if c { 1 } else { return }) + 3",
        "let x: UInt8 = (if c { 1 + (if c { 2 } else { 3 }) } else { 4 }) + 5",
        "let x: Int8 = -(if c { 1 } else { 2 })",
        "let x: Int8 = -(unsafe 1)",
        "let x: Int8 = -(-(if c { 1 } else { 2 }) + 3)",
        "let x: Double = 1 + (if c { 1 } else { 2 })",
        "let x: Float = 0.5 + (if c { 1 } else { 2 })",
        "let x: Float = (if c { 1 } else { 0.5 }) * 2",
        "let x: [2 of UInt8] = [(if c { 1 } else { 2 }) + 3, 4]",
    ])
    func `an operator whose operands wait for a type takes the type its position expects`(body: String) {
        #expect(errorLines(of: "\(body)\n_ = copy x") == [])
    }

    @Test(arguments: [
        "let x = u + ((if c { 1 } else { 2 }) + 3)",
        "let x = (if c { 1 } else { 2 }) * 3 - u",
        "var x = copy u\nx += (if c { 1 } else { 2 }) + 3",
        "var x = copy u\nx -= unsafe 1 * 2",
    ])
    func `an operator whose operands wait for a type takes the type of the other operand`(body: String) {
        #expect(errorLines(of: "\(body)\nlet y: UInt8 = copy x\n_ = y") == [])
    }

    @Test(arguments: [
        ("(if c { 1 } else { 2 }) + 3", "Int"),
        ("(if c { 1 } else { 2 }) + 0.5", "Double"),
        ("(if c { 1 } else { 0.5 }) + 2", "Double"),
        ("0.5 - (unsafe 1)", "Double"),
        ("-(if c { 1 } else { 0.5 })", "Double"),
        ("1 + (2 + (if c { 1 } else { 0.5 }))", "Double"),
    ])
    func `an operator whose operands wait for a type settles to a Double where a float literal is part of either`(
        value: String,
        type: String,
    ) {
        // A type that doesn't widen from the value's own shows which it is.
        #expect(errorLines(of: "let x = \(value)\nlet y: Bool = copy x\n_ = y") == [
            "5:15: error[E0213]: expected Bool, found \(type)",
        ])
    }

    @Test(arguments: [
        // Both overloads have '+', and Int is the default.
        ("wide((if c { 1 } else { 2 }) + 3)", "Int"),
        // Only a signed type has '-', and only an integer type has '%', wherever it stands.
        ("signed(-(if c { 1 } else { 2 }))", "Int8"),
        ("signed((if c { -(unsafe 1) } else { 2 }) + 3)", "Int8"),
        ("whole((if c { 5 % 2 } else { 1 }) + 1)", "Int32"),
        ("whole((unsafe 0.5) * 2)", "Float"),
        // Each value that an 'if' alone ends in counts.
        ("signed(if c { 1 } else { 200 })", "UInt8"),
    ])
    func `an operator whose operands wait for a type picks the overload that has every operator in it`(
        call: String,
        type: String,
    ) {
        #expect(errorLines(of: "let x: \(type) = \(call)\n_ = x") == [])
    }

    @Test(arguments: [
        ("let x: UInt8 = (if c { 300 } else { 2 }) + 3", "4:24: error[E0217]: the literal doesn't fit in a UInt8"),
        ("let x: UInt8 = -(if c { 1 } else { 2 })", "4:16: error[E0259]: '-' needs a signed operand, found UInt8"),
        ("let x: UInt8 = -(-(if c { 1 } else { 2 }))", "4:16: error[E0259]: '-' needs a signed operand, found UInt8"),
        ("let x: UInt8 = 1 + (if c { 1 } else { 2.5 }) + 3.5", "4:39: error[E0434]: a float literal can't be a UInt8"),
        ("let x: Bool = (if c { 1 } else { 2 }) + 3", "4:15: error[E0213]: expected Bool, found Int"),
        (
            "let x: Bool = (if c { 1 } else { 9223372036854775808 }) + 3",
            "4:34: error[E0217]: the literal doesn't fit in an Int",
        ),
        (
            "let x: Int = (if c { 1 } else { c }) + 3",
            "4:22: error[E0254]: the 'if' gives Bool in one branch and Int in another",
        ),
        (
            "let x: Double = (if c { 1 } else { 2 }) % 3",
            "4:17: error[E0258]: '%' needs integer operands, found Double and Double",
        ),
        ("let x: Int = 1 + -[1]", "4:18: error[E0259]: '-' needs a signed operand, found [1 of Int]"),
        // An overload is picked with no arithmetic worked out, so a literal in an operand doesn't count against it.
        ("_ = signed(-(if c { 1 } else { 200 }))", "4:32: error[E0217]: the literal doesn't fit in an Int8"),
    ])
    func `a mistake in an operator whose operands wait for a type is one error`(body: String, expected: String) {
        #expect(errorLines(of: body) == [expected])
    }

    @Test(arguments: [
        // The values fit both overloads, and neither takes an Int for every one of them.
        ("_ = pair((if c { 1 } else { 2 }) + 3, 5)", ["3:5: error[E0260]: the call fits more than one 'pair'"]),
        // The same call with a typed operand picks the one overload that takes it.
        ("let n = 1\n_ = pair((if c { copy n } else { 2 }) + 3, 5)", []),
    ])
    func `an operator whose operands wait for a type fits every overload that takes a number`(
        call: String,
        expected: [String],
    ) {
        let overloads = """
            func pair(_ n: Int, _ m: Int8) -> Int { copy n + Int(m) }
            func pair(_ n: Int8, _ m: Int8) -> Int8 { copy n + copy m }
            """
        #expect(errorLines(inMain: "let c = true\n\(call)", beside: overloads) == expected)
    }

    @Test func `an operator whose operands wait for a type picks a type's own function over one outside`() {
        // Each function gives a type of its own, so the types of the 'let's say which one each call reaches.
        let source = """
            func pair(_ n: Int, _ m: Int8) -> Int { copy n + Int(m) }
            struct Holder(var n: Int) {
                static func pair(_ n: Int8, _ m: Int8) -> Int8 { copy n + copy m }
                static func call(_ c: Bool) {
                    let own: Int8 = pair((if c { 1 } else { 2 }) + 3, 5)
                    let n = 1
                    let outer: Int = pair((if c { copy n } else { 2 }) + 3, 5)
                    _ = own
                    _ = outer
                }
            }
            """
        #expect(errorLines(inMain: "Holder.call(true)", beside: source) == [])
    }

    @Test(arguments: [
        // The arrays share the type [1 of Double], which '==' doesn't take.
        ("_ = [1] == [1.5]", "4:5: error[E0216]: '==' can't compare [1 of Double] values"),
        // Two counts share no type, so each array keeps its own.
        (
            "_ = [1] == [1.5, 2]",
            "4:5: error[E0214]: '==' needs operands of the same type, found [1 of Int] and [2 of Double]",
        ),
    ])
    func `a comparison of two untyped arrays settles both to one default type where one takes them`(
        body: String,
        expected: String,
    ) {
        #expect(errorLines(of: body) == [expected])
    }

    @Test func `an operator in a call that fails reports its operands' own errors and no missing type`() {
        #expect(errorLines(of: "nothing((if c { 1 } else { 9223372036854775808 }) + 3)") == [
            "4:1: error[E0206]: 'nothing' isn't declared",
            "4:28: error[E0217]: the literal doesn't fit in an Int",
        ])
        #expect(errorLines(of: "nothing([] + 3)") == ["4:1: error[E0206]: 'nothing' isn't declared"])
    }
}
