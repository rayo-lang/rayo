import RayoDiagnostics
import RayoSyntaxTestSupport
import Testing

/// The types that the tests of this file extend.
private let types = """
    struct Hero(var hp: Int, let id: Int) {
        func rank() -> Int { id }
        static func cap() -> Int { 9 }
    }
    enum Mood { case calm, angry(Int) }
    """

/// What checking `source` beside `types` reports. The lines of `source` come first, so they keep their numbers.
private func errorLines(_ source: String, main: String = "") -> [String] {
    diagnostics("\(source)\n\(types)\nfunc main() { \(main) }").map(\.description)
}

struct `An 'extension'` {
    @Test(arguments: [
        // A plain, a 'mutating', a 'consuming' and a static function of a struct, and of an enum.
        ("extension Hero { func twice() -> Int { hp * 2 } }", "print(Hero(hp: 1, id: 2).twice())"),
        ("extension Hero { mutating func hit() { hp -= 1 } }", "var h = Hero(hp: 1, id: 2)\nh.hit()\nprint(h.hp)"),
        ("extension Hero { consuming func end() -> Int { hp } }", "print(Hero(hp: 1, id: 2).end())"),
        ("extension Hero { static func low() -> Int { cap() } }", "print(Hero.low())"),
        ("extension Mood { func isCalm() -> Bool { true } }", "print(Mood.calm.isCalm())"),
        ("extension Mood { mutating func ease() { self = .calm } }", "var m = Mood.angry(1)\nm.ease()\n_ = consume m"),
        ("extension Mood { consuming func end() -> Mood { consume self } }", "_ = Mood.calm.end()"),
        ("extension Mood { static func worst() -> Mood { .angry(9) } }", "_ = Mood.worst()"),
        // The members of a body and of two extensions reach each other, and 'Self' names the type.
        (
            "extension Hero { func a() -> Int { rank() + self.b() } }\n"
                + "extension Hero { func b() -> Int { Self.cap() } }",
            "print(Hero(hp: 1, id: 2).a())",
        ),
        // Overloads may be split between them.
        ("extension Hero { func rank(_ n: Int) -> Int { rank() + n } }", "print(Hero(hp: 1, id: 2).rank(1))"),
        // A type of the language takes members too, under its own name or C's.
        ("extension Int { func doubled() -> Int { self * 2 } }", "let x = 4\nprint(x.doubled())"),
        ("extension Int { static func cap(_ x: Int) -> Int { x } }", "print(Int.cap(5))"),
        ("extension Float { func half() -> Float { self / 2 } }", "let x: Float = 4\n_ = x.half()"),
        ("extension Bool { func flipped() -> Bool { !self } }", "print(true.flipped())"),
        ("extension CInt { func next() -> CInt { self + 1 } }", "let x: Int32 = 4\n_ = x.next()"),
        // An 'init' delegates to a struct's primary one, and assigns 'self' in a type that has none.
        ("extension Hero { init(_ n: Int) { self.init(hp: n, id: n) } }", "print(Hero(3).hp)"),
        ("extension Mood { init(_ n: Int) { self = .angry(n) } }", "_ = Mood(3)"),
        (
            "extension Int { init(_ b: Bool) { self = if b { 1 } else { 0 } } }",
            "let n: Int8 = 2\nprint(Int(true) + Int(n))",
        ),
    ])
    func `adds members to a type, which code calls as those in the type's body`(source: String, main: String) {
        #expect(errorLines(source, main: main).isEmpty)
    }

    @Test func `of a type of the prelude adds to the members that the prelude declares`() {
        let prelude = parseSource("struct Dice(let sides: Int) { func top() -> Int { sides } }").file
        let source = """
            extension Dice { func twice() -> Int { top() + self.top() } }
            func use(_ n: Int) {}
            func main() {
                let dice = Dice(sides: 6)
                use(dice.top())
                use(dice.twice())
            }
            """
        #expect(diagnostics(source, besidePrelude: prelude).map(\.description).isEmpty)
    }

    @Test func `in the prelude adds members that a program calls, and adds to`() {
        let prelude = parseSource("extension Int { func doubled() -> Int { self * 2 } }").file
        let source = """
            extension Int { func tripled() -> Int { self.doubled() + self } }
            func use(_ n: Int) {}
            func main() {
                let x = 4
                use(x.doubled())
                use(x.tripled())
            }
            """
        #expect(diagnostics(source, besidePrelude: prelude).map(\.description).isEmpty)
    }

    @Test(arguments: [
        ("nope", "1:11: error[E0205]: 'nope' isn't a type"),
        ("main", "1:11: error[E0205]: 'main' isn't a type"),
        ("[2 of Int]", "1:11: error[E0466]: an extension of [2 of Int] isn't supported yet"),
        ("*Int", "1:11: error[E0466]: an extension of *Int isn't supported yet"),
        ("Void", "1:11: error[E0466]: an extension of Void isn't supported yet"),
        ("()", "1:11: error[E0466]: an extension of Void isn't supported yet"),
    ])
    func `of anything but a scalar type, a struct or an enum is one error`(type: String, error: String) {
        #expect(errorLines("extension \(type) { func f() {} }") == [error])
    }

    @Test func `of a type that failed reports nothing more`() {
        let reported = errorLines("struct S(let a: Nope)\nextension S { func f() -> Int { a } }")
        #expect(reported.count == 1)
    }

    @Test func `that lists a protocol gives one error for it, and still adds its members`() {
        let source = "extension Hero: Copyable { func f() -> Int { 1 } }"
        #expect(errorLines(source, main: "print(Hero(hp: 1, id: 2).f())") == [
            "1:17: error[E0467]: an extension can't list a protocol yet",
        ])
    }

    @Test func `of a 'static if' that failed leaves the uses of its members with no error of their own`() {
        let source = "static if nope { extension Int { func f() {}\nstatic func g() {} } }"
        #expect(errorLines(source, main: "let x = 1\nx.f()\nInt.g()").count == 1)
    }
}

struct `An 'extension' that fails` {
    /// The members that each extension of these tests adds, which a body, a call and the type's own body use.
    private static let members = """
        func percent(_ n: Int) -> Int { n }
        static func cap() -> Int { 1 }
        init(flag b: Bool) { self = 1 }
        """
    private static let uses = "let x = 2\nprint(x.percent(5))\nprint(Int.cap())\nprint(Int(flag: true))"

    @Test(arguments: [
        ("extension Itn {", "1:11: error[E0205]: 'Itn' isn't a type"),
        ("extension (Int) {", "1:12: error[E0108]: expected ')' after '(', found 'Int'"),
        ("extension: Int {", "1:10: error[E0109]: expected a type, found ':'"),
        ("extension {", "1:11: error[E0109]: expected a type, found '{'"),
        ("extension Int: {", "1:16: error[E0109]: expected a type, found '{'"),
        ("extension Int, UInt {", "1:14: error[E0110]: expected '{' to begin a block, found ','"),
        ("extension Int<Int> {", "1:14: error[E0110]: expected '{' to begin a block, found '<'"),
    ])
    func `gives one error, whatever uses its members`(header: String, error: String) {
        #expect(errorLines("\(header)\n\(Self.members)\n}", main: Self.uses) == [error])
    }

    @Test func `gives one error where something follows its body, whatever uses its members`() {
        #expect(errorLines("extension Int {\n\(Self.members)\n} 1", main: Self.uses).count == 1)
    }

    @Test(arguments: [
        ("extension Int, UInt {", "1:14: error[E0110]: expected '{' to begin a block, found ','"),
        ("extension Int.Small {", "1:14: error[E0110]: expected '{' to begin a block, found '.'"),
    ])
    func `gives one error where its header goes on after a type, whatever type has its members`(
        header: String,
        error: String,
    ) {
        let uses = "let x: UInt = 2\nprint(x.percent(5))\nprint(UInt.cap())\n_ = UInt(flag: true)"
        #expect(errorLines("\(header)\n\(Self.members)\n}", main: uses) == [error])
    }

    @Test(arguments: [
        ("[2 of Int]", "let a = [1, 2]\nprint(a.sum())"),
        ("*Int", "var n = 1\nlet p = unsafe ptr(to: mutable n)\nprint(p.sum())"),
    ])
    func `of a type that takes no members leaves only the uses on that type with no error`(type: String, use: String) {
        let main = "\(use)\nHero(hp: 1, id: 2).sum()"
        #expect(errorLines("extension \(type) { func sum() -> Int { 1 } }", main: main) == [
            "1:11: error[E0466]: an extension of \(type) isn't supported yet",
            "\(7 + use.split(separator: "\n").count):20: error[E0270]: Hero has no member 'sum'",
        ])
    }

    @Test(arguments: ["struct S(let a: Nope)", "struct S(let a: )"])
    func `for its type alone leaves the uses of its members' names on other types with their errors`(type: String) {
        let source = "\(type)\nextension S { init(_ n: Int) { self.init(a: n) }\nfunc sum() -> Int { 1 } }"
        let reported = errorLines(source, main: "Hero(hp: 1, id: 2).sum()\nlet h: Bool = Hero(hp: 1, id: 2)")
        #expect(reported.dropFirst() == [
            "9:34: error[E0270]: Hero has no member 'sum'",
            "10:15: error[E0213]: expected Bool, found Hero",
        ])
    }

    @Test(arguments: [
        // An initializer, a method, a static function and a function of the module.
        "init(flag b: Bool) { self = 1 }", "func rank(_ n: Bool) {}", "static func cap(_ n: Bool) {}",
        "func help(_ n: Bool) {}", "static func Mood() {}",
    ])
    func `leaves each call that fits another declaration of the name with its value`(member: String) {
        let source = """
            extension Itn { \(member) }
            func help() -> Int { 1 }
            struct Bag(let mood: Mood) {
                func rank() -> Int { help() }
                func other() -> Mood { let m = Mood.calm; return consume m }
            }
            """
        let uses = """
            let h = Hero(hp: 1, id: 2)
            let a: Bool = h.rank()
            let b: Bool = Hero.cap()
            let c: Bool = help()
            let d: Bool = UInt(3)
            h.lost()
            """
        #expect(errorLines(source, main: uses) == [
            "1:11: error[E0205]: 'Itn' isn't a type",
            "13:15: error[E0213]: expected Bool, found Int",
            "14:15: error[E0213]: expected Bool, found Int",
            "15:15: error[E0213]: expected Bool, found Int",
            "16:15: error[E0213]: expected Bool, found UInt",
            "17:3: error[E0270]: Hero has no member 'lost'",
        ])
    }

    @Test(arguments: [
        ("init(flag b: Bool) { self = 1 }", "_ = Hero(flag: true)\n_ = Mood(flag: true)\n_ = Int(flag: true)"),
        ("func rank(_ n: Bool) {}", "h.rank(true)"),
        ("func cap() {}", "h.cap()"),
        ("func hp(_ n: Int) {}", "h.hp(1)"),
        ("static func cap(_ n: Bool) {}", "Hero.cap(true)"),
        ("static func calm(_ n: Bool) {}", "Mood.calm(true)"),
    ])
    func `leaves each call that fits no declaration of the name with no error`(member: String, uses: String) {
        let main = "let h = Hero(hp: 1, id: 2)\n_ = h.hp\n\(uses)"
        #expect(errorLines("extension Itn { \(member) }", main: main) == ["1:11: error[E0205]: 'Itn' isn't a type"])
    }

    @Test func `leaves the bare uses of its members in the type's own body with no error`() {
        let source = """
            extension Piar {
                func both() -> Int { 1 }
                static func one() -> Int { 1 }
            }
            struct Pair(let a: Int) {
                func twice() -> Int { both() + self.both() + one() }
                static func f() { _ = one() }
            }
            """
        #expect(errorLines(source) == ["1:11: error[E0205]: 'Piar' isn't a type"])
    }

    @Test(arguments: [
        ("init(b Bool) { self = 1 }", "let u: UInt8 = 3\nlet t: Bool = Int(u)", "8:15"),
        ("func twice( {}\nfunc twice() -> Int { self * 2 }", "let x = 3\nlet t: Bool = x.twice()", "9:15"),
        ("static func cap( {}\nstatic func cap() -> Int { 9 }", "\nlet t: Bool = Int.cap()", "9:15"),
        // A method and a static function of one name are told apart by what the call is made through.
        ("static func cap() {}\nstatic func cap() {}\nfunc cap(x: Int) -> Int { x }", "let t: Bool = 3.cap(x: 1)",
         "9:29"),
    ])
    func `in one member alone leaves each call that fits another of its name with its value`(
        members: String,
        uses: String,
        mismatch: String,
    ) {
        let reported = errorLines("extension Int { \(members) }", main: uses)
        #expect(reported.count == 2)
        #expect(reported.last?.hasPrefix("\(mismatch): error[E0213]: expected Bool") == true, "\(reported)")
    }

    @Test(arguments: [
        ("init(b Bool) { self = 1 }", "_ = Int(b: true)"),
        ("func twice( {}\nfunc twice() -> Int { self * 2 }", "let x = 3\n_ = x.twice(1)"),
        ("static func cap( {}\nstatic func cap() -> Int { 9 }", "_ = Int.cap(1)"),
    ])
    func `in one member alone leaves a call that fits none of its name with no error`(members: String, uses: String) {
        #expect(errorLines("extension Int { \(members) }", main: uses).count == 1)
    }

    @Test(arguments: [
        ("func half() -> Int { 1 }\nfunc half() -> Bool { true }",
         "let x = 3\nlet a: Int = x.half()\nlet b: Bool = x.half()"),
        ("mutating func half() {}\nfunc half() {}", "let x = 3\nx.half()"),
        ("static func half() -> Int { 1 }\nstatic func half() -> Bool { true }",
         "let a: Int = Int.half()\nlet b: Bool = Int.half()"),
    ])
    func `to tell two members apart leaves the calls that fit both with no error`(members: String, uses: String) {
        #expect(errorLines("extension Int { \(members) }", main: uses).count == 1)
    }

    @Test func `to tell a case and a function apart leaves the calls that fit both with no error`() {
        let source = "extension Mood { static func angry(_ n: Int) -> Int { n } }"
        #expect(errorLines(source, main: "let a: Int = Mood.angry(1)\nlet b: Mood = Mood.angry(1)").count == 1)
    }

    @Test(arguments: [
        ("struct Twin(let b: Int)", "5:8"), ("func Twin() {}", "5:6"), ("enum Twin { case a }", "5:6"),
    ])
    func `to tell which of two declarations it names leaves the first one's body with no error`(
        second: String,
        place: String,
    ) {
        let source = """
            struct Twin(let a: Int) {
                func sum() -> Int { rank() + self.rank() + cap() + Self.cap() }
                static func make() -> Twin { Self(flag: true) }
            }
            \(second)
            extension Twin {
                func rank() -> Int { a }
                static func cap() -> Int { 1 }
                init(flag: Bool) { self.init(a: 1) }
            }
            """
        #expect(errorLines(source) == ["\(place): error[E0207]: 'Twin' is already declared"])
    }

    @Test(arguments: ["struct Box(let n: Int)", "enum Box", "extension Hero"])
    func `because it is in another declaration's body leaves the uses of its members with no error`(outer: String) {
        let body = (outer.hasPrefix("enum") ? "case a\n" : "") + "extension Int {\n\(Self.members)\n}"
        let reported = errorLines("\(outer) {\n\(body)\n}", main: Self.uses)
        #expect(reported.count == 1)
        #expect(reported.first?.contains("E0275") == true, "\(reported)")
    }

    @Test(arguments: [
        ("struct Box(let i: Inner)\nextension Box { struct Inner(let n: Int) }", "2:24: error[E0275]"),
        // So does one in the type's own body, and one of a 'static if' that failed.
        ("struct Box {\nextension Box { struct Inner(let n: Int) }\nfunc f(x: Inner) -> Int { 1 }\n}",
         "2:1: error[E0275]"),
        ("static if nope { extension Hue { struct Inner } }\nenum Hue { case a(Inner) }", "1:11: error[E0410]"),
    ])
    func `because it holds a type leaves the type's uses in the body with no error`(source: String, error: String) {
        let reported = errorLines(source)
        #expect(reported.count == 1)
        #expect(reported.first?.hasPrefix(error) == true, "\(reported)")
    }

    @Test func `and whose type is declared twice leaves the uses of a type that it holds with no error`() {
        let source = """
            struct Twin(let a: Int) { func f(x: Inner) -> Int { 1 } }
            struct Twin(let b: Int)
            extension Twin { struct Inner(let n: Int) }
            """
        #expect(errorLines(source).map { $0.prefix(19) } == ["2:8: error[E0207]: ", "3:25: error[E0275]:"])
    }

    @Test(arguments: ["Mood.angry", ".angry"])
    func `in one member tells a call that fits a case from one that fits none, with or without the type`(name: String) {
        let source = "extension Mood { static func angry( {} }\nfunc use(_ m: Mood) -> Int { 1 }"
        let fitting = "let a: Bool = use(\(name)(1))\nlet b: Mood = \(name)(2)"
        let reported = errorLines(source, main: fitting)
        #expect(reported.count == 2)
        #expect(reported.last == "8:29: error[E0213]: expected Bool, found Int")
        #expect(errorLines(source, main: "_ = use(\(name)(true))\nlet b: Mood = \(name)()").count == 1)
    }

    @Test func `in one initializer leaves an implicit call that fits another with the error it has without it`() {
        let source = "extension Mood { init(n: Int) { self = .angry(n) }\ninit(b Bool) {} }"
        let reported = errorLines(source, main: "let m: Mood = .init(n: 1)")
        #expect(reported.count == 2)
        #expect(reported.last?.contains("E0458") == true, "\(reported)")
    }

    @Test func `and may add to any type leaves an overloaded call to the function whose type's case fits`() {
        let source = """
            extension Itn { static func angry() {} }
            enum Hue { case angry(Bool) }
            func use(_ m: Mood) -> Int { 1 }
            func use(_ h: Hue) -> Int { 1 }
            """
        let uses = "let a: Bool = use(.angry(true))\nlet b: Bool = use(.angry(1))\n_ = use(.angry())"
        #expect(errorLines(source, main: uses) == [
            "1:11: error[E0205]: 'Itn' isn't a type",
            "10:29: error[E0213]: expected Bool, found Int",
            "11:15: error[E0213]: expected Bool, found Int",
        ])
    }

    @Test func `and may add to any type leaves an implicit call that fits no case with no error`() {
        let source = "extension Itn { static func angry() {}\nstatic func calm(_ n: Int) {} }"
        let uses = "let a: Mood = .angry()\nlet b: Mood = .calm(1)\nlet c: Mood = .angry(1)"
        #expect(errorLines(source, main: uses) == ["1:11: error[E0205]: 'Itn' isn't a type"])
    }

    @Test func `leaves a bare call that a failed function of the module may take with no error`() {
        let source = """
            func help( {}
            struct Pair(let a: Int) {
                func help(_ n: Int) -> Int { n }
                func both() -> Int { help() }
                func one() -> Bool { help(1) }
            }
            """
        let reported = errorLines(source)
        #expect(reported.count == 2)
        #expect(reported.last == "5:26: error[E0213]: expected Bool, found Int")
    }

    @Test func `leaves a use of any other name with its error, and a field with its value`() {
        let main = "let h = Hero(hp: 1, id: 2)\nprint(h.hp)\nh.lost()\nHero.lost()"
        #expect(errorLines("extension Itn { func hp() {} }", main: main) == [
            "1:11: error[E0205]: 'Itn' isn't a type",
            "9:3: error[E0270]: Hero has no member 'lost'",
            "10:6: error[E0270]: Hero has no member 'lost'",
        ])
    }
}

struct `A member of an 'extension'` {
    /// What checking reports of a declaration that no body holds.
    private static let unsupported =
        "error[E0275]: this declaration isn't supported in the body of a type or an extension"

    @Test(arguments: [
        ("func rank() -> Int { 1 }", "1:23: error[E0202]: 'Hero.rank()' is declared more than once", "3:10"),
        ("static func cap() -> Int { 1 }", "1:30: error[E0202]: 'Hero.cap()' is declared more than once", "4:17"),
        (
            "mutating func rank() {}",
            "1:32: error[E0418]: 'Hero.rank()' and 'mutating Hero.rank()' differ only in how they take 'self', "
                + "so no call could tell them apart",
            "3:10",
        ),
    ])
    func `that the type's body has is an error, which points to the one in the body`(
        member: String,
        error: String,
        first: String,
    ) {
        // The extension comes first in the source, and still adds to what the body declares.
        let source = "extension Hero { \(member) }\n\(types)\nfunc main() {}"
        let reported = diagnostics(source)
        #expect(reported.map(\.description) == [error])
        #expect(reported.flatMap(\.notes).map(\.description) == ["\(first): note: first declared here"])
    }

    @Test func `that an earlier extension adds is an error, which points to the first`() {
        let member = "extension Int { func f() {} }"
        let reported = diagnostics("\(member)\n\(member)\nfunc main() {}")
        #expect(reported.map(\.description) == ["2:22: error[E0202]: 'Int.f()' is declared more than once"])
        #expect(reported.flatMap(\.notes).map(\.description) == ["1:22: note: first declared here"])
    }

    @Test(arguments: [
        // A field, a case with a payload and one without, and the primary initializer that the header declares.
        ("extension Hero { func hp() -> Int { 1 } }",
         "1:23: error[E0419]: Hero has a field and a method both called 'hp'", "2:17"),
        ("extension Mood { static func calm() -> Mood { .calm } }",
         "1:30: error[E0202]: 'Mood.calm()' is declared more than once", "6:18"),
        ("extension Mood { static func angry(_ n: Int) -> Mood { .calm } }",
         "1:30: error[E0202]: 'Mood.angry(_: Int)' is declared more than once", "6:24"),
        ("extension Hero { init(hp: Int, id: Int) { self.init(hp: hp, id: id) } }",
         "1:18: error[E0461]: 'Hero.init(hp: Int, id: Int)' takes the same arguments as the primary initializer "
             + "'Hero(hp: Int, id: Int)'", "2:8"),
        // The language's own conversion, which no source declares.
        ("extension Int { init(_ n: UInt) { self = 1 } }",
         "1:17: error[E0202]: 'Int.init(_: UInt)' is declared more than once", nil),
    ] as [(String, String, String?)])
    func `that clashes with what the type itself has is an error, which points to where the source declares that`(
        source: String,
        error: String,
        first: String?,
    ) {
        let reported = diagnostics("\(source)\n\(types)\nfunc main() {}")
        #expect(reported.map(\.description) == [error])
        let expected = first.map { "\($0): note: first declared here" }
        #expect(reported.flatMap(\.notes).map(\.description) == [expected].compactMap(\.self))
    }

    @Test(arguments: [
        (
            "deinit {}",
            "2:5: error[E0465]: a 'deinit' in an extension isn't supported yet; declare it in the type's body",
        ),
        ("struct Inner()", "2:12: \(unsupported)"),
        ("extern(c) func f()", "2:20: \(unsupported)"),
        ("case brave", "2:5: error[E0162]: an extension can't add a case; declare it in the enum's body"),
    ])
    func `of a kind that it can't hold is one error, and the code after it is still checked`(
        member: String,
        error: String,
    ) {
        for type in ["Hero", "Int"] {
            let source = "extension \(type) {\n    \(member)\n    func g() { lost() }\n}"
            #expect(errorLines(source, main: "lost()") == [
                error,
                "3:16: error[E0206]: 'lost' isn't declared",
                "10:15: error[E0206]: 'lost' isn't declared",
            ])
        }
    }

    @Test(arguments: [
        ("extension Hero { func f() { lost() } }", "1:29: error[E0206]: 'lost' isn't declared"),
        ("extension Int { static func f() { lost() } }", "1:35: error[E0206]: 'lost' isn't declared"),
        ("extension Bool { init(_ n: Int) { lost() } }", "1:35: error[E0206]: 'lost' isn't declared"),
    ])
    func `reports its errors though 'main' never reaches it`(source: String, error: String) {
        #expect(errorLines(source) == [error])
    }

    @Test func `is missing from a type that has none of its name, whatever else the type has`() {
        let added = "extension Int { func f() {}\nstatic func g() {} }"
        #expect(errorLines(inMain: "let x = 1\nx.h()\nx.g()\nInt.f()\nInt.h()", beside: added) == [
            "3:3: error[E0270]: Int has no member 'h'",
            "4:1: error[E0417]: 'g' is a static member of Int; call it on the type, as 'Int.g'",
            "5:5: error[E0424]: 'f' is a method of Int; call it on a value of the type",
            "6:5: error[E0270]: Int has no member 'h'",
        ])
    }
}

struct `A call of a number type's name` {
    @Test(arguments: [
        ("Int(-1)", true),
        ("UInt(-1)", false),
        ("Int8(300)", false),
    ])
    func `still takes a literal as a value of the type where an extension adds an 'init'`(call: String, fits: Bool) {
        // Compare the call with the same call of a type with no extension.
        let main = "func main() { _ = \(call) }"
        let added = ["Int", "UInt", "Int8"]
            .map { "extension \($0) { init(_ b: Bool) { self = if b { 1 } else { 0 } } }" }
            .joined(separator: "\n")
        let plain = diagnostics(main).map(\.code)
        #expect(diagnostics("\(main)\n\(added)").map(\.code) == plain)
        #expect(plain.isEmpty == fits)
    }
}
