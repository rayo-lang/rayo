import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
import Testing

struct EnumTests {
    @Test func `testing one case compares its discriminant with the declaration index`() throws {
        // Lower a match that tests one case.
        let program = try lowered("""
            enum State { case ready, running, done }
            func main() {
                let s = State.running
                when s { .running { _ = 1 } else {} }
            }
            """)
        let body = try program.body(of: "main.main()")
        let statements = body.blocks.flatMap(\.statements)

        // It reads the discriminant and compares it with the case's index.
        #expect(statements.contains {
            if case .compute(_, .operand(.read(let place, _)), _) = $0, place.steps == [.discriminant] {
                return true
            }
            return false
        })
        #expect(statements.contains {
            if case .compute(_, .binary(.comparison(.equal), _, .constant(.integer(1, .uint8))), _) = $0 {
                return true
            }
            return false
        })

        // One test needs no switch.
        #expect(!body.blocks.contains {
            if case .switchInt = $0.terminator {
                return true
            }
            return false
        })
    }

    @Test func `a nested match tests discriminants before borrowing the selected payload`() throws {
        let program = try lowered("""
            enum Inner { case idle, hit(Int) }
            enum Outer { case miss(Bool), wrap(Inner) }
            func main() {
                let e = Outer.wrap(.hit(5))
                when &e { .wrap(.hit(n)) { _ = copy n } else {} }
            }
            """)
        let body = try program.body(of: "main.main()")
        let wrap = EnumCaseID(index: 1, name: "wrap")
        let hit = EnumCaseID(index: 1, name: "hit")
        let inner = PlaceStep.payload(wrap, 0)
        let number = PlaceStep.payload(hit, 0)
        var reads: [[PlaceStep]] = []
        var borrows: [[PlaceStep]] = []
        for block in body.blocks {
            block.forEachEffect { effect in
                switch effect {
                case .read(let place, _) where !place.steps.isEmpty:
                    reads.append(place.steps)
                case .begin(_, let access) where !access.place.steps.isEmpty:
                    borrows.append(access.place.steps)
                default:
                    break
                }
            }
        }
        #expect(reads.contains([.discriminant]))
        #expect(reads.contains([inner, .discriminant]))
        #expect(borrows == [[inner, number]])
    }

    @Test func `payloads of distinct cases may alias even when their nested fields differ`() {
        let first = EnumCaseID(index: 0, name: "first")
        let second = EnumCaseID(index: 1, name: "second")
        let root = Place(root: .local(LocalID(index: 0)))
        let a = root.appending(.payload(first, 0))
        let b = root.appending(.payload(second, 0))
        #expect(a.appending(.field(0)).mayOverlap(b.appending(.field(1))))
        #expect(!a.mayOverlap(root.appending(.payload(first, 1))))
        #expect(!a.mayOverlap(root.appending(.discriminant)))
        #expect(!a.mustContain(b))
    }

    @Test func `nested grouped patterns share a single copy of the innermost body`() throws {
        let nested = (0..<5).reduce("record()") { body, _ in "when e { .a, .b { \(body) } }" }
        let program = try lowered("""
            enum E { case a, b }
            func record() {}
            func main() { let e = E.a; \(nested) }
            """)
        let lines = IRPrinter.text(of: program).split(separator: "\n")
        #expect(lines.filter { $0.contains("call \"main.record()\"") }.count == 1)
    }

    @Test func `an exhaustive single arm has no path around its body`() throws {
        let program = try lowered("""
            enum Only { case item(Int) }
            func main() {
                let e = Only.item(5)
                when consume e { .item(n) { _ = n } }
            }
            """)
        let body = try program.body(of: "main.main()")
        #expect(!body.blocks.contains { block in
            block.terminator.successors.count > 1
        })
    }

    @Test func `a mutable match preserves the identity of each distinct payload binding`() throws {
        let program = try lowered("""
            enum Pair { case values(Int, Int) }
            func main() {
                var p = Pair.values(1, 2)
                when mutable p { .values(a, b) { a += b; b += 1 } }
            }
            """)
        let body = try program.body(of: "main.main()")
        let bindings = body.locals.filter { $0.kind == .refVar }.compactMap(\.name)
        #expect(bindings.filter { $0 == "a" }.count == 1)
        #expect(bindings.filter { $0 == "b" }.count == 1)
    }

    @Test func `a borrowed match never moves its subject`() throws {
        let program = try lowered("""
            enum E { case idle, hit(Int) }
            func main() {
                let e = E.hit(5)
                when &e { .hit(n) { _ = copy n } .idle {} }
            }
            """)
        let body = try program.body(of: "main.main()")
        let index = try #require(body.locals.firstIndex {
            if case .source("e", _, _, _) = $0 { return true }
            return false
        })
        var reads = 0
        for block in body.blocks {
            block.forEachEffect { effect in
                switch effect {
                case .move(let place, _) where place.local?.index == index: Issue.record("moved borrowed e")
                case .begin(_, let access) where access.place.local?.index == index:
                    #expect(access.kind == .read)
                    reads += 1
                default: break
                }
            }
        }
        #expect(reads == 1)
    }

    @Test func `the tag counts cases independently of payload size and method position`() throws {
        let program = try lowered("""
            enum Event {
                case stop, pair(Int, ready: Bool)
                func done() -> Bool { self == .stop }
                case pause, resume(Int)
            }
            func main() {}
            """)
        let lines = IRPrinter.text(of: program).split(separator: "\n").filter { $0.hasPrefix("  case ") }
        #expect(lines == ["  case 0 stop", "  case 1 pair(Int, ready: Bool)", "  case 2 pause", "  case 3 resume(Int)"])
    }

    @Test func `a guarded match calls the subject producer only once`() throws {
        let program = try lowered("""
            enum Event { case idle, hit(Int) }
            func make() -> Event { .hit(4) }
            func main() {
                when make() {
                    .hit(n) where n > 0 { _ = n }
                    .hit(_) {}
                    .idle {}
                }
            }
            """)
        let lines = IRPrinter.text(of: program).split(separator: "\n")
        #expect(lines.filter { $0.contains("call \"main.make()\"") }.count == 1)
    }

    @Test(arguments: [
        ".a(n), .b(n) { _ = copy n } .c {} .d {}",
        ".c {} .a(n), .b(n) { _ = copy n } .d {}",
        ".c, .d {} .a(n), .b(n) { _ = copy n }",
        ".a(n), .b(n) where n > 1 { _ = copy n } else {}",
        ".a(1), .b(2) {} .a(n), .b(n) where n > 1 { _ = copy n } else {}",
    ])
    func `a match reads its subject's tag once, however many patterns an arm has`(arms: borrowing String) throws {
        // Lower a match whose arm binds a name in either of two patterns.
        let program = try lowered("""
            enum E { case a(Int), b(Int), c, d }
            func main() {
                let e = E.a(1)
                when &e { \(copy arms) }
            }
            """)
        let body = try program.body(of: "main.main()")

        // Count the reads of the tag.
        var reads = 0
        for block in body.blocks {
            block.forEachEffect { effect in
                if case .read(let place, _) = effect, place.steps == [.discriminant] {
                    reads += 1
                }
            }
        }
        #expect(reads == 1)
    }

    @Test(arguments: [
        (".a(_) {} .b(_) {} .c {} .d {}", 1),
        (".a(_), .b(_) {} else {}", 1),
        (".a(n), .b(n) { _ = copy n } .c {} .d {}", 1),
        (".a(_), .b(_) where flag {} .a(_) {} .b(_) {} .c {} .d {}", 2),
        (".a(1) {} .a(_) {} .b(_) {} .c {} .d {}", 1),
        (".a(_) {} else {}", 0),
        (".a(1) {} .b(2) {} else {}", 0),
    ])
    func `patterns that only name cases share a switch, up to a guard or a pattern that tests more`(
        arms: borrowing String,
        switches: consuming Int,
    ) throws {
        // Lower a match of these arms.
        let program = try lowered("""
            enum E { case a(Int), b(Int), c, d }
            func main() {
                let e = E.a(1)
                let flag = true
                when &e { \(copy arms) }
            }
            """)
        let body = try program.body(of: "main.main()")

        // Count the blocks that end in a switch.
        let found = body.blocks.filter {
            if case .switchInt = $0.terminator {
                true
            } else {
                false
            }
        }
        #expect(found.count == switches)
    }

    @Test(arguments: [("idle, chase(target: Int)", 1), ("chase(target: Int), idle", 0)])
    func `the printed tag follows the case position even if no code constructs the other case`(
        cases: consuming String, tag: consuming Int
    ) throws {
        let program = try lowered("enum State { case \(cases) }\nfunc main() { _ = State.chase(target: 1) }")
        let text = IRPrinter.text(of: program)
        #expect(text.contains("enum State"))
        #expect(text.contains("case \(tag) chase(target: Int)"))
    }
}
