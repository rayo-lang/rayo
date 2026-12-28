import RayoDiagnostics
import Testing

/// Types that can't be copied, each for a reason of its own, beside some that can.
private let types = """
    struct Ticket(let seat: Int): ~Copyable
    struct Hand(var ticket: Ticket)
    struct Hero(var id: Int, var hand: Hand)
    enum Fare { case free, paid(ticket: Ticket), pair(Int, Hand) }
    enum Seal: ~Copyable { case whole, broken }
    enum Mode { case on, off }
    struct Wallet(var slots: [2 of Ticket])
    struct Pointing(var ticket: *Ticket)
    struct Point(var x: Int)
    struct Torch(let id: Int) { deinit { print(id) } }
    struct Pack(var torches: [2 of Torch])
    enum Loot { case none, lit(Torch) }
    """

/// The cause that blames `type`, which `steps` lead to, for `reason`.
private func cause(
    _ steps: PartPath.Step...,
    blaming type: TypeName = "Ticket",
    for reason: MoveOnlyCause.Reason = .optsOut,
) -> MoveOnlyCause {
    var path = PartPath()
    for step in steps {
        path.append(step)
    }
    return MoveOnlyCause(path: path, type: type, reason: reason)
}

/// The errors in the body of a function that takes `parameters`, beside `types`.
private func errors(taking parameters: String, in body: String) -> [ErrorCode] {
    errors("func main() {}\nfunc f(\(parameters)) {\n\(body)\n}\n\(types)")
}

struct `A copy of a move-only value` {
    @Test(arguments: [
        ("Ticket", cause()),
        ("Hand", cause(.named("ticket"))),
        ("Hero", cause(.named("hand"), .named("ticket"))),
        ("Fare", cause(.payload(ofCase: "paid"), .named("ticket"))),
        ("Wallet", cause(.named("slots"), .element)),
        ("[2 of Hand]", cause(.element, .named("ticket"))),
        ("Seal", cause(blaming: "Seal")),
        ("Torch", cause(blaming: "Torch", for: .declaresDeinit)),
        ("Pack", cause(.named("torches"), .element, blaming: "Torch", for: .declaresDeinit)),
        ("Loot", cause(.payload(ofCase: "lit"), blaming: "Torch", for: .declaresDeinit)),
    ])
    func `is an error that names the type to blame and the path to it`(type: String, cause: MoveOnlyCause) {
        let found = errors(taking: "_ x: &\(type)", in: "_ = copy x")
        #expect(found == [.copyOfMoveOnly(type: .named(type), cause: cause)])
    }

    @Test func `covers the whole 'copy' and its message says what can't be copied`() {
        let source = "func main() {}\nfunc f(_ x: &Hero) {\n_ = copy x.hand\n}\n\(types)"
        let reported = diagnostics(source)
        #expect(coveredText(reported, in: source) == ["copy x.hand"])
        #expect(reported.map(\.description) == [
            "3:5: error[E0438]: can't copy a Hand, since 'ticket' holds a Ticket, which is declared '~Copyable'",
        ])
    }

    @Test(arguments: ["Mode", "Pointing", "Point", "[2 of Point]"])
    func `is no error for a type that holds nothing move-only, or only a pointer to it`(type: String) {
        #expect(errors(taking: "_ x: &\(type)", in: "_ = copy x").isEmpty)
    }
}

struct `A type's list of protocols` {
    @Test(arguments: [
        "struct S(let a: Int): Copyable", "enum E: Copyable { case a(Int) }", "struct S(var p: *Ticket): Copyable",
    ])
    func `may list 'Copyable' on a type that is copyable`(declaration: String) {
        #expect(errors("func main() {}\n\(declaration)\n\(types)").isEmpty)
    }

    @Test(arguments: [
        ("struct S(var hand: Hand): Copyable", cause(.named("hand"), .named("ticket"))),
        ("enum E: Copyable { case a, b(Ticket) }", cause(.payload(ofCase: "b"))),
        ("struct S(var fares: [2 of Fare]): Copyable",
         cause(.named("fares"), .element, .payload(ofCase: "paid"), .named("ticket"))),
    ])
    func `can't list 'Copyable' on a type that isn't, and names what makes it move-only`(
        declaration: String,
        cause: MoveOnlyCause,
    ) {
        let source = "func main() {}\n\(declaration)\n\(types)"
        let reported = diagnostics(source)
        let name = TypeName(stringLiteral: declaration.hasPrefix("struct") ? "S" : "E")
        #expect(reported.map(\.code) == [.listedCopyableIsMoveOnly(type: name, cause: cause)])
        #expect(coveredText(reported, in: source) == ["Copyable"])
    }

    @Test(arguments: [
        ("Copyable, ~Copyable", ErrorCode.copyableAndMoveOnly, "~Copyable"),
        ("~Copyable, Copyable", .copyableAndMoveOnly, "Copyable"),
        ("Copyable, Copyable", .protocolListedTwice(name: "Copyable"), "Copyable"),
        ("~Copyable, ~Copyable", .protocolListedTwice(name: "~Copyable"), "~Copyable"),
        ("Hashable", .unsupportedConformance, "Hashable"),
        ("~Sendable", .unsupportedConformance, "~Sendable"),
        ("ImplicitlyCopyable", .unsupportedConformance, "ImplicitlyCopyable"),
        ("[2 of Copyable]", .unsupportedConformance, "[2 of Copyable]"),
        ("Point", .unsupportedConformance, "Point"),
        ("Copyable, Hashable", .unsupportedConformance, "Hashable"),
    ])
    func `takes 'Copyable' or '~Copyable' once, and anything else in it is one error`(
        list: String,
        expected: ErrorCode,
        covered: String,
    ) {
        for declaration in ["struct S(let a: Int): \(list)", "enum E: \(list) { case a }"] {
            let source = "func main() {}\n\(declaration)\n\(types)"
            let reported = diagnostics(source)
            #expect(reported.map(\.code) == [expected])
            #expect(coveredText(reported, in: source) == [covered])
        }
    }

    @Test(arguments: ["struct Copyable", "func Copyable() {}"], ["Copyable", "~Copyable"])
    func `names the module's own declaration where one is called 'Copyable', and says that it hides the protocol`(
        declaration: String,
        entry: String,
    ) {
        let source = "func main() {}\n\(declaration)\nstruct S(let a: Int): \(entry)"
        #expect(diagnostics(source).map(\.description) == [
            "3:23: error[E0446]: the module's own 'Copyable' hides the protocol here; rename it to list the protocol",
        ])
    }
}

struct `A move-only place written bare` {
    @Test(arguments: [
        ("take(x)", "'take' takes a Ticket; write 'consume x'"),
        ("let y = x", "a 'let' can't borrow 'x'; write 'consume x', or '&x' and declare 'ref let'"),
        ("var y = Ticket(seat: 1)\ny = x", "an assignment can't borrow 'x'; write 'consume x'"),
        ("_ = x", "an assignment can't borrow 'x'; write 'consume x'"),
        ("let y = [x, Ticket(seat: 1)]", "an array literal's element takes a Ticket; write 'consume x'"),
    ])
    func `where its value must be owned names 'consume' and not 'copy'`(statement: String, message: String) {
        let source = "func main() {}\nfunc take(_ t: Ticket) {}\nfunc f(_ x: Ticket) {\n\(statement)\n}\n\(types)"
        #expect(diagnostics(source).map(\.code.message) == [message])
    }

    @Test(arguments: [
        ("take(s)", "'take' takes a Seal; write 'consume s'"),
        ("when s { .whole {} else {} }", "write 'consume s', '&s' or 'mutable s' as the subject of 'when'"),
        ("for one in [s] { _ = consume one }", "an array literal's element takes a Seal; write 'consume s'"),
    ])
    func `of an enum with no payload needs a mark too, since '~Copyable' ends its implicit copies`(
        statement: String,
        message: String,
    ) {
        let source = "func main() {}\nfunc take(_ s: Seal) {}\nfunc f(_ s: Seal) {\n\(statement)\n}\n\(types)"
        #expect(diagnostics(source).map(\.code.message) == [message])
    }

    @Test func `as a statement says to write 'consume', or to remove a statement that can drop nothing`() {
        #expect(errors(taking: "_ x: Ticket", in: "_ = 1\nx") == [.unusedValue(type: "Ticket", drop: .consume)])
        #expect(errors(taking: "_ x: &Hand", in: "_ = 1\nx.ticket") == [.uselessPlace(place: "x.ticket")])
    }

    @Test(arguments: [
        ("[consume x][0]", "[consume x]"),
        ("Wallet(slots: [consume x, Ticket(seat: 1)]).slots[1]", "Wallet(slots: [consume x, Ticket(seat: 1)])"),
        ("[Point(x: x.seat)][0]", "[Point(x: x.seat)]"),
    ])
    func `as a statement that names an element of a temporary says to drop the whole value, as a copyable one does`(
        statement: String,
        holder: String,
    ) {
        #expect(errors(taking: "_ x: Ticket", in: "_ = 1\n\(statement)")
            == [.partOfUnusedValue(place: statement, holder: holder)])
        #expect(errors(taking: "_ x: Ticket", in: "_ = 1\n_ = \(holder)").isEmpty)
    }

    @Test func `as a statement that names an element of a lent place says to remove it`() {
        let element = "(if c { a } else { b })[0]"
        let reported = errors(taking: "_ a: &[2 of Ticket], _ b: &[2 of Ticket], _ c: Bool", in: "_ = 1\n\(element)")
        #expect(reported == [.uselessPlace(place: element)])
    }

    @Test(arguments: [
        ("if c { let y = x()\n&y } else { &z }",
         "'y' ends with its block before 'r' does; declare 'let' and write 'consume y'"),
        ("if c { let y = [x()]\n&y[0] } else { &z }",
         "'y[0]' ends with its block before its value is used; hold the value in a local declared outside the block"),
    ])
    func `that a 'ref let' outlives names only what can hold its value`(value: String, message: String) {
        let body = "ref let r = \(value)\nlook(r)"
        let functions = "func x() -> Ticket { Ticket(seat: 1) }\nfunc look(_ t: &Ticket) {}"
        let source = "func main() {}\nfunc f(_ z: &Ticket, _ c: Bool) {\n\(body)\n}\n\(functions)\n\(types)"
        #expect(diagnostics(source).map(\.code.message) == [message])
    }
}

struct `An array of move-only values` {
    @Test(arguments: ["Ticket(seat: 1)", "consume x", "x", "copy x"])
    func `can't be made by '.init(repeating:)', which copies its value into each element`(value: String) {
        let source = "func main() {}\nfunc f(_ x: Ticket) {\nlet a: [2 of Ticket] = .init(repeating: \(value))\n}\n"
            + types
        let reported = diagnostics(source)
        #expect(reported.map(\.code) == [.copyOfMoveOnly(type: "Ticket", cause: cause())])
        #expect(coveredText(reported, in: source) == [value])
    }

    @Test func `is made by an array literal`() {
        #expect(errors(taking: "_ x: Ticket", in: "let a = [consume x, Ticket(seat: 2)]\n_ = consume a").isEmpty)
    }
}
