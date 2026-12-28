import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// The members in the body of the first declaration of `source`, and what parsing `source` reports.
private func members(of source: String) -> (members: [Declaration], errors: [String]) {
    let (file, diagnostics) = parseSource(source)
    return (file.declarations.first?.members ?? [], diagnostics.map(\.description))
}

/// How many statements the `deinit` that `member` declares runs, or nil where it declares none.
private func statementCount(ofDeinit member: Declaration) -> Int? {
    guard case .deinitializer(let deinitializer) = member.kind else {
        return nil
    }
    return deinitializer.body.statements.count
}

struct `A 'deinit'` {
    @Test(arguments: ["struct Torch(let id: Int)", "enum Torch"])
    func `is a member of a struct's or an enum's body, beside its functions`(header: String) {
        let (members, errors) = members(of: "\(header) {\n    func f() {}\n    deinit { print(id)\nprint(1) }\n}")
        #expect(errors.isEmpty)
        #expect(members.map(statementCount) == [nil, 2])
        #expect(members.map(\.name) == ["f", nil])
    }

    @Test func `covers its keyword and its block, and declares no type`() throws {
        let source = "struct Torch {\n    deinit { print(1) }\n}"
        let member = try #require(members(of: source).members.first)
        let bytes = Array(source.utf8)[member.location.start.offset..<member.location.end.offset]
        #expect(String(decoding: bytes, as: UTF8.self) == "deinit { print(1) }")
        #expect(!member.declaresType)
    }

    @Test func `is among what the error says to begin a declaration with in a type's body alone`() {
        #expect(members(of: "struct Torch {\n    let id = 1\n}").errors == [
            "2:5: error[E0104]: expected 'func', 'deinit', 'struct', 'enum' or 'extern' to begin a declaration, "
                + "found 'let'",
        ])
        #expect(members(of: "let id = 1").errors == [
            "1:1: error[E0104]: expected 'func', 'struct', 'enum' or 'extern' to begin a declaration, found 'let'",
        ])
    }

    @Test(arguments: [
        ("deinit() { print(1) }", "2:11: error[E0154]: a 'deinit' takes no parameters; remove the parentheses"),
        ("deinit(x: Int, y) { print(1) }",
         "2:11: error[E0154]: a 'deinit' takes no parameters; remove the parentheses"),
        ("deinit -> Int { print(1) }", "2:12: error[E0155]: a 'deinit' returns nothing; remove the '->' and its type"),
        ("mutating deinit { print(1) }", "2:5: error[E0156]: a 'deinit' takes no modifier; remove 'mutating'"),
        ("static deinit { print(1) }", "2:5: error[E0156]: a 'deinit' takes no modifier; remove 'static'"),
        ("extern(c) deinit { print(1) }", "2:5: error[E0156]: a 'deinit' takes no modifier; remove 'extern'"),
    ])
    func `with a part that only a function has gives one error, and keeps its body`(member: String, error: String) {
        let (members, errors) = members(of: "struct Torch {\n    \(member)\n    func f() {}\n}")
        #expect(errors == [error])
        #expect(members.map(statementCount) == [1, nil])
    }

    @Test func `with several such parts gives an error for each`() {
        let (members, errors) = members(of: "struct Torch {\n    mutating static deinit() -> Int { print(1) }\n}")
        #expect(errors == [
            "2:5: error[E0156]: a 'deinit' takes no modifier; remove 'mutating'",
            "2:14: error[E0156]: a 'deinit' takes no modifier; remove 'static'",
            "2:27: error[E0154]: a 'deinit' takes no parameters; remove the parentheses",
            "2:30: error[E0155]: a 'deinit' returns nothing; remove the '->' and its type",
        ])
        #expect(members.map(statementCount) == [1])
    }

    @Test func `with a '->' and no type after it gives one error, and keeps its body`() {
        let (members, errors) = members(of: "struct Torch {\n    deinit -> { print(1) }\n    func f() {}\n}")
        #expect(errors == ["2:15: error[E0109]: expected a type, found '{'"])
        #expect(members.map(statementCount) == [1, nil])
    }

    @Test func `with parentheses that nothing closes gives one error`() {
        let (_, errors) = members(of: "struct Torch {\n    deinit( { print(1) }\n}")
        #expect(errors == ["2:11: error[E0154]: a 'deinit' takes no parameters; remove the parentheses"])
    }

    @Test func `keeps its body where a statement in it fails`() {
        let (members, errors) = members(of: "struct Torch {\n    deinit { print( }\n    func f() {}\n}")
        #expect(errors == ["2:21: error[E0115]: expected an expression, found '}'"])
        #expect(members.map(statementCount) == [1, nil])
    }

    @Test func `without a block fails, and stays in the tree as one that failed`() {
        let (members, errors) = members(of: "struct Torch {\n    deinit\n    func f() {}\n}")
        #expect(errors == ["2:11: error[E0110]: expected '{' to begin a block, found a newline"])
        guard members.count == 2, case .failed(let failed) = members[0].kind else {
            Issue.record("expected a failed declaration beside a function, found \(members)")
            return
        }
        #expect(failed.kind == .deinitializer)
        #expect(failed.name == nil)
    }

    @Test func `is read at a file's top level too, where a modifier before it is the only syntax error`() {
        let (file, diagnostics) = parseSource("static deinit { print(1) }\ndeinit {}\nfunc f() {}")
        #expect(diagnostics.map(\.description) == ["1:1: error[E0156]: a 'deinit' takes no modifier; remove 'static'"])
        #expect(file.declarations.map(statementCount) == [1, 0, nil])
    }

    @Test func `ends a function before it that is never closed, and is still read`() {
        // The function's own closing brace is taken for the one that the 'when' lacks.
        let source = """
            struct S {
                func f() {
                    when m {
                        else {}
                        print(1)
                }
                deinit {
                    when m {
                        3 4 {}
                        .b { copy }
                    }
                }
            }
            """
        #expect(parseSource(source).diagnostics.map(\.code) == [
            .unclosedBlock(found: .token("print")), .missingBlock(found: .token("4")),
            .missingCopiedName(found: .token("}")),
        ])
    }

    @Test func `that is never closed ends before a function after it, which is still read`() {
        // The closing brace of the 'deinit' is taken for the one that the 'when' lacks.
        let source = """
            struct S {
                deinit {
                    when m {
                        else {}
                        print(1)
                }
                func f() {
                    when m {
                        3 4 {}
                        .b { copy }
                    }
                }
            }
            """
        #expect(parseSource(source).diagnostics.map(\.code) == [
            .unclosedBlock(found: .token("print")),
            .missingBlock(found: .token("4")),
            .missingCopiedName(found: .token("}")),
        ])
    }
}

struct `The word 'deinit'` {
    @Test func `names a member after a '.', where the checker reports it`() {
        #expect(parseSource("func f() {\n    torch.deinit()\n    print(torch.deinit)\n}").diagnostics.isEmpty)
    }

    @Test func `after a '.' declares nothing, so an arm that fails before it ends where it should`() {
        let source = """
            func f() {
                when m {
                    3 4 { t.deinit() }
                    .b { copy }
                }
            }
            """
        #expect(parseSource(source).diagnostics.map(\.code) == [
            .missingBlock(found: .token("4")),
            .missingCopiedName(found: .token("}")),
        ])
    }

    @Test func `labels an argument, as any keyword does`() {
        #expect(parseSource("func f(deinit x: Int) { f(deinit: 1) }").diagnostics.isEmpty)
    }

    @Test func `names nothing else`() {
        let codes = parseSource("func f() {\n    let deinit = 1\n    deinit()\n}").diagnostics.map(\.code)
        #expect(codes == [.missingBindingName(found: .token("deinit")), .missingExpression(found: .token("deinit"))])
    }
}
