import RayoDiagnostics
import Testing

struct EnumTests {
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
        ("when s { .off {} .on(_) {} }", .bareEnumSubject),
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
