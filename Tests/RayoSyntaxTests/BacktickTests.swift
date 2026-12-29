import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct `A word in backticks` {
    @Test(arguments: Keyword.allCases)
    func `is an identifier where it is a keyword, apart from the keyword`(keyword: Keyword) {
        let (tokens, diagnostics) = tokenize("`\(keyword.rawValue)` \(keyword.rawValue)")
        #expect(diagnostics.isEmpty)
        #expect(tokens.map(\.kind) == [.identifier("`\(keyword.rawValue)`"), .keyword(keyword), .eof])
    }

    @Test(arguments: ["mutate", "get", "set", "move", "of", "error", "prefix", "union", "borrows", "outlives"])
    func `is the same identifier without them where it is a keyword only in some places`(word: String) {
        let (tokens, diagnostics) = tokenize("`\(word)` \(word)")
        #expect(diagnostics.isEmpty)
        #expect(tokens.map(\.kind) == [.identifier(word), .identifier(word), .eof])
    }

    @Test(arguments: ["``", "`foo`", "`_`", "`inits`", "`1`", "` init`", "`a.b`", "`init + `", "`+`", "`é`"])
    func `that is no keyword gives one error, which covers the backticks and the text`(quoted: String) {
        let source = "func f() {\n    let \(quoted) = 1\n    g()\n}"
        #expect(syntaxErrors(in: source).map(\.description) == [
            "2:9: error[E0007]: backticks go only around a keyword",
        ])
        #expect(tokenize(source).tokens.map(\.kind).filter { $0 == .invalid }.count == 1)
    }

    @Test(arguments: [
        ("let `init = 1", "`init"),
        ("let ` = 1", "`"),
        ("g(`in: 1)", "`in"),
        ("let a = `é", "`"),
    ])
    func `that no second one closes on its line gives one error, which covers the word`(
        statement: String,
        covered: String,
    ) throws {
        let source = "func f() {\n    \(statement)\n    let `init` = 1\n}"
        let diagnostics = syntaxErrors(in: source)
        #expect(diagnostics.map(\.code) == [.unclosedBacktick])

        // Find the text that the error covers.
        let range = try #require(diagnostics.first?.range)
        let bytes = Array(source.utf8)[range.start.offset..<range.end.offset]
        #expect(String(decoding: bytes, as: UTF8.self) == covered)
    }

    @Test func `that the file ends inside gives one error`() {
        #expect(tokenize("`").diagnostics.map(\.code) == [.unclosedBacktick])
        #expect(tokenize("`init").diagnostics.map(\.code) == [.unclosedBacktick])
    }

    @Test(arguments: ["g(`in: 1, `nil`)", "let a = `init + `nil`", "let `init = 1 // `init`"])
    func `that no second one closes gives one error, though others follow it on the line`(statement: String) {
        #expect(syntaxErrors(in: "func f() {\n    \(statement)\n}").count == 1)
    }

    @Test func `gives an error of its own for each of two that are no keywords`() {
        #expect(tokenize("`a` + `b`").diagnostics.map(\.code) == [.quotedNonkeyword, .quotedNonkeyword])
    }

    @Test(arguments: Keyword.allCases.map(\.rawValue) + ["of", "borrows"])
    func `names anything a declaration declares, and each use of it`(word: String) {
        let name = "`\(word)`"
        let source = """
            struct \(name)(let \(name): Int, var b: \(name)) { deinit {} }
            enum E: \(name) { case \(name), a(\(name): Int) }
            extern(c) func \(name)(\(name): Int)
            func f(\(name): Int, _ \(name): *\(name)) -> [2 of \(name)] {
                let \(name): \(name) = \(name), b = 1
                for \(name) in \(name) { }
                \(name).\(name) = \(name)(\(name): copy \(name))
                consume \(name)[0]
                \(name)(&\(name), mutable \(name))
                when \(name) { .\(name)(\(name): \(name)) { } }
            }
            """
        #expect(syntaxErrors(in: source).map(\.description) == [])
    }

    @Test(arguments: Keyword.allCases)
    func `labels a parameter and an argument as the word does without them`(keyword: Keyword) throws {
        // The first parameter's label is its name, and the second's is written.
        let word = keyword.rawValue
        let file = parseSource("func f(`\(word)`: Int, `\(word)` b: Int) { f(`\(word)`: 1, \(word): 2) }").file
        guard case .function(let function)? = file.declarations.first?.kind,
              case .call(_, let arguments)? = file.firstFunctionBody?.singleExpression?.kind else {
            Issue.record("expected a function that makes a call")
            return
        }
        #expect(function.parameters.map(\.label) == [word, word])
        #expect(function.parameters.map(\.identifier.text) == ["`\(word)`", "b"])
        #expect(arguments.map(\.label) == [word, word])
    }

    @Test(arguments: Keyword.allCases)
    func `names the member that the word names after a '.', unless the word has a meaning there`(
        keyword: Keyword,
    ) throws {
        // A type's initializers, its `deinit` and the type itself are no members that a program names, and after a
        // value, `.alloc` begins an allocation.
        let word = keyword.rawValue
        let reserved = [Keyword.`init`, .deinit, .`self`]
        let implicit = reserved.contains(keyword) ? word : "`\(word)`"
        let explicit = keyword == .alloc ? word : implicit

        // The backticks always name the member.
        #expect(try memberName(in: ".`\(word)`") == "`\(word)`")
        #expect(try memberName(in: "x.`\(word)`") == "`\(word)`")
        #expect(try memberName(in: ".\(word)") == implicit)
        #expect(try memberName(in: "x.\(word)") == explicit)
    }

    @Test func `is never the keyword that it is without them`() {
        #expect(syntaxErrors(in: "func f(x: [2 `of` Int]) {}").map(\.code) == [
            .missingArrayOf(found: .token("`of`")),
        ])
        #expect(syntaxErrors(in: "`func` f() {}").map(\.code) == [
            .missingDeclaration(keywords: .inFile, found: .token("`func`")),
        ])
    }
}

/// The name of the member that `expression`, such as `x.hp` or `.zero`, takes.
private func memberName(in expression: String) throws -> String {
    let body = try #require(parseSource("func f() { \(expression) }").file.firstFunctionBody)
    let kind = try #require(body.singleExpression?.kind)
    let member: Identifier? = switch kind {
    case .name(.implicit, let member),
        .name(.explicit, let member):
        member
    default:
        nil
    }
    return try #require(member).text
}
