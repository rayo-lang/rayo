import RayoDiagnostics
import Testing

/// Types and functions that the tests' sources use.
private let declarations = """
    struct Item(var id: Int)
    struct Bag(var item: Item, var count: Int)
    enum Mode { case on, off }
    func make() -> Item { Item(id: 1) }
    """

/// The errors in `function`, beside `declarations`.
private func errors(in function: String) -> [ErrorCode] {
    errors("func main() {}\n\(function)\n\(declarations)")
}

struct `'consume x' as a statement` {
    @Test(arguments: [
        "func f(_ x: Item) { let n = 1\nconsume x\nprint(n) }",
        "func f(_ x: Item) { consume x }",
        "func f(_ x: Item) -> Void { consume x }",
        "func f(_ x: Bag) { consume x.item }",
        "func f(_ n: Int) { consume n }",
        "func f(_ x: Item, _ c: Bool) { if c { consume x } else { consume x } }",
        "func f(_ x: Item, _ m: Mode) { when m { .on { consume x } .off { consume x } } }",
        "func f(_ x: Item) { unsafe { consume x } }",
        "func f(_ x: Item) { while true { consume x\nreturn } }",
    ])
    func `ends the value, which needs no '_ ='`(function: String) {
        #expect(errors(in: function).isEmpty)
    }

    @Test(arguments: [
        "func f(_ x: Item) -> Item { consume x }",
        "func f(_ x: Item, _ c: Bool) -> Item { if c { consume x } else { make() } }",
        "func f(_ x: Item, _ c: Bool) { let y = if c { consume x } else { make() }\nconsume y }",
        "func f(_ x: Item) { let y = unsafe { consume x }\nconsume y }",
    ])
    func `gives the value where the function writes its result type or a branch's value is used`(function: String) {
        #expect(errors(in: function).isEmpty)
    }

    @Test func `gives a function its result type inside parentheses, as any other expression does`() {
        #expect(errors(in: "func f(_ x: Item) { (consume x) }\nfunc g(_ x: Item) -> Item { f(consume x) }").isEmpty)
    }

    @Test func `is written in place of a value that no code uses, where the value may move`() {
        let source = "func main() {}\nfunc f(_ x: Item) {\nx\nlet n = 1\nn\n}\n\(declarations)"
        #expect(diagnostics(source).map(\.description) == [
            "3:1: error[E0235]: the Item value isn't used; write 'consume' before it to drop it",
            "5:1: error[E0235]: the Int value isn't used; write '_ =' before it to drop it",
        ])
    }
}

struct `The result of a function whose body is only 'consume x'` {
    @Test(arguments: [
        ("let y = drop(consume x)", "drop(consume x)"),
        ("var y = make()\ny = drop(consume x)", "drop(consume x)"),
        ("keep(drop(consume x))", "drop(consume x)"),
        ("print(drop(consume x).id)", "drop(consume x)"),
        ("print(1 + drop(consume x))", "drop(consume x)"),
        ("let y = [drop(consume x)]", "drop(consume x)"),
        ("return drop(consume x)", "drop(consume x)"),
        ("let y = unsafe { drop(consume x) }", "drop(consume x)"),
        ("let y = if c { make() } else { drop(consume x) }", "drop(consume x)"),
        ("let y = if c { drop(consume x) } else { make() }", "drop(consume x)"),
        ("keep(if c { drop(consume x) } else { make() })", "drop(consume x)"),
        ("let y: Item = if c { drop(consume x) } else { make() }", "drop(consume x)"),
        ("let y = when m { .on { drop(consume x) } .off { make() } }", "drop(consume x)"),
        ("let y = [drop(consume x), make()]", "drop(consume x)"),
        ("let y = [make(), drop(consume x)]", "drop(consume x)"),
        ("let y = [[drop(consume x)], [make()]]", "drop(consume x)"),
        ("print(-count(1))", "count(1)"),
        ("print(count(1) + 1)", "count(1)"),
        ("print([count(1), 2][0])", "count(1)"),
        ("print(pick(m) == .on)", "pick(m)"),
        ("print(.on == pick(m))", "pick(m)"),
        ("let y = if c { pick(m) } else { .on }", "pick(m)"),
        ("let y = if c { .on } else { pick(m) }", "pick(m)"),
        ("let y = if c { [.on] } else { if c { [pick(m)] } else { [] } }", "pick(m)"),
        ("let y = when m { .on { pick(m) } .off { .on } }", "pick(m)"),
        ("let y = when m { .on { .on } .off { pick(m) } }", "pick(m)"),
        ("let y = [pick(m), .on]", "pick(m)"),
        ("let y = [.on, pick(m)]", "pick(m)"),
        ("let y = [[pick(m)], []]", "pick(m)"),
        ("let y = [[], [pick(m)]]", "pick(m)"),
        ("print((unsafe { pick(m) }) == .on)", "pick(m)"),
        ("print(unsafe pick(m) == .on)", "pick(m)"),
        ("print((if c { pick(m) } else { m }) == .on)", "pick(m)"),
        ("print(.on == (if c { pick(m) } else { .on }))", "pick(m)"),
        ("print(-(if c { count(1) } else { 1 }))", "count(1)"),
        ("when if c { pick(m) } else { .on } { .on {} .off {} }", "pick(m)"),
        ("when pick(m) { .on {} .off {} }", "pick(m)"),
        ("print(when pick(m) { .on { 1 } .off { 2 } })", "pick(m)"),
        ("for i in count(1) { print(i) }", "count(1)"),
        ("for i in unsafe { count(1) } { print(i) }", "count(1)"),
        ("for i in 0..<count(1) { print(i) }", "count(1)"),
    ])
    func `can't be used, and the one error says to write the result type`(statement: String, covered: String) {
        let functions = """
            func drop(_ item: Item) { consume item }
            func keep(_ item: Item) { consume item }
            func pick(_ item: Mode) { consume item }
            func count(_ item: Int) { consume item }
            """
        let parameters = "_ x: Item, _ c: Bool, _ m: Mode"
        let source = "func main() {}\nfunc f(\(parameters)) -> Item {\n\(statement)\nreturn make()\n}\n"
            + "\(functions)\n\(declarations)"
        let reported = diagnostics(source)
        let name = String(covered.prefix { $0 != "(" })
        #expect(reported.map(\.code) == [.resultOfDroppingBody(name: name, place: "item")])
        #expect(coveredText(reported, in: source) == [covered])
    }

    @Test(arguments: [
        "drop(consume x)",
        "(drop(consume x))",
        "unsafe drop(consume x)",
        "_ = drop(consume x)",
        "_ = unsafe { drop(consume x) }",
        "_ = if c { drop(consume x) } else { drop(consume x) }",
        "return drop(consume x)",
        "return if c { drop(consume x) } else { drop(consume x) }",
        "if c { drop(consume x) } else { drop(consume x) }",
    ])
    func `is Void, which a statement and a function that returns nothing may have`(statement: String) {
        let functions = "func drop(_ item: Item) { consume item }\nfunc through(_ item: Item) { drop(consume item) }"
        #expect(errors(in: "func f(_ x: Item, _ c: Bool) {\n\(statement)\n}\n\(functions)").isEmpty)
    }

    @Test func `is the declared type where the function writes one`() {
        let function = "func drop(_ item: Item) -> Void { consume item }\nfunc f(_ x: Item) { let y = drop(consume x) }"
        #expect(errors(in: function) == [.voidLocal(name: "y", type: "Void")])
    }
}
