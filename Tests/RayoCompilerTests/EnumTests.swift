import RayoDiagnostics
import Testing

struct EnumTests {
    @Test func `a nested guard return keeps both match subjects borrowed`() {
        let source = """
            enum E { case n(Int) }
            func main() {
                let a = E.n(1)
                let b = E.n(2)
                when &a {
                    .n where when &b {
                        .n where if true { _ = consume a; _ = consume b; return } else { true } { true }
                        else { false }
                    } {}
                    else {}
                }
            }
            """
        #expect(errors(source) == [
            .movedWhileBorrowed(name: "a", borrowed: "a"), .movedWhileBorrowed(name: "b", borrowed: "b"),
        ])
    }

    @Test(arguments: ["return", "break", "continue"])
    func `a guard cannot consume its subject before jumping out`(jump: consuming String) {
        let source = """
            enum E { case on(Int), off }
            func main() {
                while true {
                    let e = E.on(1)
                    when &e {
                        .on where if true { _ = consume e; \(jump) } else { true } { print(1) }
                        else {}
                    }
                    break
                }
            }
            """
        #expect(errors(source).contains(.movedWhileBorrowed(name: "e", borrowed: "e")))
    }

    @Test func `a consuming match keeps its subject borrowed through a returning guard`() {
        let source = """
            enum E { case on(Int), off }
            func reset(_ e: mutable &E) { e = .off }
            func main() {
                var e = E.on(1)
                when consume e {
                    .on where if true { reset(mutable e); return } else { true } {}
                    else {}
                }
            }
            """
        #expect(errors(source).contains(.changedWhileBorrowed(name: "e", borrowed: "e")))
    }

    @Test(arguments: ["&s", "mutable s", "consume s"])
    func `a guard may only borrow its payload for reading`(subject: consuming String) {
        let source = """
            enum E { case n(Int) }
            func test(_ n: mutable &Int) -> Bool { n += 1; return true }
            func main() {
                var s = E.n(1)
                when \(subject) { .n(x) where test(mutable x) { print(x) } else {} }
            }
            """
        #expect(errors(source) == [.mutableOfReferenceLet(name: "x")])
    }

    @Test func `a payload field cannot be moved out through a mutable match`() {
        let source = """
            struct Item(var count: Int)
            enum E { case item(Item) }
            func main() {
                var e = E.item(Item(count: 2))
                when mutable e { .item(i) { let x = consume i.count; print(x) } }
            }
            """
        #expect(errors(source) == [.moveFieldFromReference(field: "i.count", local: "i")])
    }

    @Test func `mutually recursive payloads cannot be stored inline`() {
        let source = """
            enum Left { case end, step(Right) }
            enum Right { case step(Left) }
            func main() {}
            """
        #expect(errors(source) == [.containsItself(name: "Left"), .containsItself(name: "Right")])
    }

    @Test func `moving a mutable payload names the borrowed binding`() {
        let source = """
            enum E { case n(Int) }
            func main() {
                var e = E.n(1)
                when mutable e { .n(x) { let y = consume x; print(y) } }
            }
            """
        #expect(errors(source).contains(.moveFromReference(name: "x")))
    }

    @Test func `a mutable payload cannot also be read by the same call`() {
        let source = """
            enum E { case n(Int) }
            func add(_ a: mutable &Int, _ b: &Int) { a += b }
            func main() {
                var e = E.n(1)
                when mutable e { .n(x) { add(mutable x, x) } }
            }
            """
        #expect(errors(source).contains(.usedWhileMutablyBorrowed(name: "x", borrowed: "x")))
    }

    @Test func `a nested mutable match keeps its subject exclusive`() {
        let source = """
            enum E { case n(Int), box }
            enum Outer { case wrap(E) }
            func main() {
                var e = Outer.wrap(.n(1))
                when mutable e {
                    .wrap(inner) {
                        when mutable inner {
                            .n(x) { inner = .box; x += 1 }
                            .box {}
                        }
                    }
                }
            }
            """
        #expect(errors(source).contains(.usedWhileMutablyBorrowed(name: "inner", borrowed: "inner")))
    }

    @Test func `distinct mutable payload fields can be lent together`() {
        let source = """
            enum E { case pair(Int, Int) }
            func add(_ a: mutable &Int, _ b: &Int) { a += b }
            func main() {
                var e = E.pair(1, 2)
                when mutable e { .pair(x, y) { add(mutable x, y) } }
            }
            """
        #expect(errors(source).isEmpty)
    }

    @Test func `a guard cannot change the borrowed subject of a consuming match`() {
        let source = """
            enum Mode { case off, on(Int) }
            func reset(_ s: mutable &Mode) -> Bool { s = .off; return true }
            func main() {
                var s = Mode.on(3)
                when consume s {
                    .on(x) where reset(mutable s) { print(x) }
                    else {}
                }
            }
            """
        #expect(errors(source).contains(.changedWhileBorrowed(name: "s", borrowed: "s")))
    }

    @Test func `a mutable payload keeps the whole enum exclusive until its last use`() {
        let source = """
            enum Mode { case off, on(Int) }
            func main() {
                var s = Mode.on(3)
                when mutable s {
                    .on(x) {
                        s = .off
                        x += 1
                    }
                    else {}
                }
                print(s == .off)
            }
            """
        #expect(errors(source).contains(.usedWhileMutablyBorrowed(name: "s", borrowed: "s")))
    }

    @Test(arguments: [
        ("when &s { .off {} .on(x) where x > 0 {} }", ErrorCode.missingCases(cases: ".on")),
        ("when s { .off {} .on(_) {} }", .bareEnumSubject(marks: PlaceMarks("s", mayMove: true, mayLend: true))),
        ("when &s { .on(x) where if true { let x = 1; x == 1 } else { false } { print(x) } else {} }",
         .alreadyDeclared(name: "x")),
        ("when &s { .on(x) where x > 0 { let x = 1; print(x) } else {} }", .alreadyDeclared(name: "x")),
        ("when consume s { .off {} .on(x) { x = 2 } }", .reassignedPayload(name: "x")),
        ("when &s { .off, .on(x) {} }", .differentBindings),
        ("when mutable s { .off {} .on(_) {} }", .mutableOfLet(name: "s")),
        ("when &s { .on(s) { print(s) } else {} }", .alreadyDeclared(name: "s")),
        ("when &s { .on(x) { let n = consume x; print(n) } else {} }", .moveFromReference(name: "x")),
    ])
    func `invalid matches identify the broken rule`(body: consuming String, expected: consuming ErrorCode) {
        let source = """
            enum Mode { case off, on(Int) }
            func main() {
                let s = Mode.on(1)
                \(body)
            }
            """
        #expect(errors(source).contains(expected))
    }

    @Test func `an enum cannot contain itself through an array in a struct`() {
        let source = """
            struct Box(let children: [2 of Tree])
            enum Tree { case leaf, node(Box) }
            func main() {}
            """
        #expect(errors(source) == [.containsItself(name: "Box"), .containsItself(name: "Tree")])
    }
}
