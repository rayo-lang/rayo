import RayoCheckedModule
import RayoDiagnostics
import RayoSema
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// A prelude that has types of its own: a struct whose methods' and static functions' result types are written or
/// given by their bodies, a struct whose parts are large, an enum, and a function that makes a struct.
private let prelude = parseSource("""
    struct Token(var value: Int, let kind: Kind) {
        static func made(_ value: Int) { Token(value: value, kind: .word) }
        func doubled() { self.value * 2 }
        mutating func clear() { self.value = 0 }
    }
    enum Kind {
        case word, number(Int)
        static func digit() -> Kind { .number(1) }
    }
    struct Block(var items: [4611686018427387904 of UInt8])
    func makeToken() { Token.made(1) }
    func show(_ token: &Token) {}
    """).file

/// The errors and warnings that `source` reports beside the prelude above, each as its position, code and message.
private func linesReported(_ source: String) -> [String] {
    diagnostics(source, besidePrelude: prelude).map(\.description)
}

/// The errors and warnings that `body`, as `main`'s body beside `declarations`, reports beside the prelude above.
private func linesReported(inMain body: String, beside declarations: String = "") -> [String] {
    linesReported("\(mainSource(body))\n\(declarations)")
}

@Suite("Types that the prelude's source declares")
struct PreludeTypeTests {
    @Test func `a program names a prelude type in signatures, fields, payloads, arrays, pointers and casts`() {
        let source = """
            func main() {
                let held = Holder(token: Token(value: 1, kind: .number(2)), kinds: [.word, Kind.digit()])
                let result = take(held.token.kind, &held)
                _ = unsafe result.cast(to: Token.self)
            }
            struct Holder(var token: Token, var kinds: [2 of Kind])
            enum Either { case left(Token), right }
            func take(_ kind: &Kind, _ holder: &Holder) -> *Holder {
                unsafe ptr(to: holder)
            }
            """
        #expect(linesReported(source) == [])
    }

    @Test func `a program uses each member of a prelude type, and the result types that their bodies give`() {
        #expect(linesReported(inMain: """
            var token = Token.made(3)
            token.clear()
            token.value = token.doubled() + 1
            let kind = when copy token.kind {
                .word { 1 }
                .number(n) { n }
            }
            let made = makeToken()
            show(token)
            show(made)
            _ = kind
            """) == [])
    }

    @Test func `a type of the program shadows the prelude's type of its name, and the two never convert`() {
        let body = """
            let own = Token(name: 1)
            show(own)
            let made: Token = makeToken()
            _ = makeToken().doubled()
            """
        #expect(linesReported(inMain: body, beside: "struct Token(var name: Int)") == [
            "3:6: error[E0213]: expected the prelude's Token, found Token",
            "4:19: error[E0213]: expected Token, found the prelude's Token",
        ])
    }

    @Test func `a pattern that matches no case of a shadowed prelude enum names the prelude's enum`() {
        // The program's `Kind` has the very cases and values that the patterns name.
        let body = """
            let token = makeToken()
            when &token.kind {
                .nope {}
                .word(on: _) {}
                .number(true) {}
                .number(wrong: _) {}
                else {}
            }
            """
        let messages = linesReported(inMain: body, beside: "enum Kind { case nope, word(on: Bool), number(Bool) }")
        #expect(messages == [
            "4:5: error[E0323]: the pattern doesn't match a case of the prelude's Kind",
            "5:5: error[E0323]: the pattern doesn't match a case of the prelude's Kind",
            "6:13: error[E0213]: expected Int, found Bool",
            "7:13: error[E0323]: the pattern doesn't match a case of the prelude's Kind",
        ])
    }

    @Test func `a function of the program shadows the prelude's type of its name`() {
        #expect(linesReported("func f(_ token: Token) {}\nfunc Token() {}") == [
            "1:17: error[E0205]: 'Token' isn't a type",
        ])
    }

    @Test func `a prelude type that failed names nothing, and the use of a failed member of another reports nothing`() {
        // The prelude's own errors are reported too, each in its source.
        let prelude = parseSource("""
            struct Bad(var part: Nope)
            struct Good(var value: Int) {
                func written() -> Nope { 1 }
                static func given() { missing }
                func works() -> Int { self.value }
            }
            """).file
        let source = """
            func main() {
                let good = Good(value: 1)
                _ = good.written()
                _ = Good.given()
                _ = good.works()
                _ = good.absent()
            }
            func f(_ bad: Bad) {}
            """
        let codes = diagnostics(source, besidePrelude: prelude).map(\.code)
        #expect(Set(codes) == [
            .notAType(name: "Nope"), .notDeclared(name: "missing"),
            .noSuchMember(type: "Good", name: "absent"), .notAType(name: "Bad"),
        ])
        #expect(codes.count == 5)
    }

    @Test func `each module's types have IDs of their own, and are laid out apart`() throws {
        // `Holder` is the program's second type, and holds one of its own beside the prelude's.
        let source = """
            struct Kind(var flag: Bool)
            struct Holder(var token: Token, var kind: Kind)
            func f(_ holder: &Holder, _ kind: &Kind, _ token: &Token) {}
            """
        let checked = Checker.check(
            .init([parseSource(source).file]),
            seeing: .init([prelude], named: .std),
            for: .host,
        )
        try #require(checked.diagnostics.isEmpty)

        // Each parameter's type is the one its module declares.
        let functions = checked.module.functions
        let f = try #require(functions.ids.map { functions[$0] }.first { $0.ownName == "f" })
        let ids = f.parameters.compactMap { parameter -> TypeID? in
            guard case .named(let id) = parameter.type else {
                return nil
            }
            return id
        }
        #expect(ids.map(\.module) == [.main, .main, .std])
        #expect(ids.map(\.name) == ["Holder", "Kind", "Token"])

        // The prelude's enum has an Int beside its tag, and the program's struct of its name a Bool alone.
        let sizes = f.parameters.map { checked.module.types.layout(of: $0.type).size }
        #expect(sizes == [32, 1, 24])
    }

    @Test func `a program's type that is too large, or contains itself, is reported whatever prelude types it holds`() {
        #expect(linesReported("""
            struct Large(var a: Block, var b: Block)
            struct Loop(var token: Token, var loop: Loop)
            """) == [
            "1:8: error[E0266]: the size of 'Large' in bytes doesn't fit in an Int",
            "2:8: error[E0239]: 'Loop' contains itself",
        ])
    }
}
