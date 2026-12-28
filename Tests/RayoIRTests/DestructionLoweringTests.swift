import RayoIR
import RayoLoweringTestSupport
import Testing

/// Types that have something to destroy, beside functions that make, take and read their values.
private let declarations = """
    struct Torch(let id: Int) {
        deinit { show(id) }
        func isLit() -> Bool { id > 0 }
        func next() -> Torch { Torch(id: id + 1) }
    }
    struct Pair(var a: Torch, var b: Torch)
    enum Slot { case full(Torch, Torch), empty }
    func torch(_ id: Int) -> Torch { Torch(id: id) }
    func slot() -> Slot { .full(torch(1), torch(2)) }
    func take(_ t: Torch) { consume t }
    func show(_ n: Int) {}
    """

/// What the function `f` of `source` does with the values it destroys, each line as the IR's text writes it, without
/// source ranges: its destructions, its calls, its jumps and its returns, in the order of the text.
private func destructions(in source: String) throws -> String {
    // Find the function's own text.
    let text = IRPrinter.text(of: try lowered("\(source)\n\(declarations)"))
    let lines = text.replacing(/\ @\d+:\d+-\d+:\d+/, with: "").split(separator: "\n")
    let start = try #require(lines.firstIndex { $0.hasPrefix("func \"main.f(") })

    // Keep what shows where each value ends.
    return lines[start...].prefix { $0 != "}" }.filter {
        $0.contains(/destroy|displace|drop|call|return|goto|branch|^bb/)
    }.map { $0.trimmingPrefix("  ") }.joined(separator: "\n")
}

struct `Where lowering destroys values` {
    @Test func `a function's end destroys its locals and then its owned parameters, last declared first`() throws {
        let source = """
            func main() { f(torch(1), torch(2)) }
            func f(_ x: Torch, _ y: Torch) {
                let a = torch(3)
                let b = torch(4)
                show(a.id + b.id + x.id + y.id)
            }
            """
        #expect(try destructions(in: source).hasSuffix("""
            destroy %3 if held
            destroy %2 if held
            destroy %1 if held
            destroy %0 if held
            return
            """))
    }

    @Test func `a statement destroys its temporaries at its end, last made first, after it stores its value`() throws {
        let source = """
            func main() { f() }
            func f() {
                let sum = torch(1).id + torch(2).id
                show(sum)
            }
            """
        let found = try destructions(in: source)
        #expect(found == """
            bb0:
            %1 = call "main.torch(_: Int)"(1)
            %2 = call "main.torch(_: Int)"(2)
            destroy %2 if held
            destroy %1 if held
            _ = call "main.show(_: Int)"(read %0)
            return
            """)
    }

    @Test func `a temporary counts as made once its value is, after those that the value is made from`() throws {
        let source = """
            func main() { f(true) }
            func f(_ c: Bool) { show((if c { torch(1).next() } else { torch(2) }).next().id) }
            """
        let found = try destructions(in: source)
        #expect(found.contains("""
            bb1:
            %3 = call "main.torch(_: Int)"(1)
            %2 = call "main.Torch.next(self: &Torch)"(a0)
            destroy %3 if held
            goto bb3
            bb2:
            %2 = call "main.torch(_: Int)"(2)
            goto bb3
            bb3:
            %1 = call "main.Torch.next(self: &Torch)"(a1)
            _ = call "main.show(_: Int)"(read %1.0)
            destroy %1 if held
            destroy %2 if held
            return
            """))
    }

    @Test func `a jump destroys what each scope it leaves holds, and a 'return' first works out its value`() throws {
        let source = """
            func main() { show(f(true)) }
            func f(_ c: Bool) -> Int {
                let a = torch(1)
                while c {
                    let b = torch(2)
                    if b.isLit() { break }
                    return b.id
                }
                return a.id
            }
            """
        let found = try destructions(in: source)
        #expect(found.hasPrefix("""
            bb0:
            %1 = call "main.torch(_: Int)"(1)
            goto bb1
            bb1:
            branch read %0, bb2, bb3
            bb2:
            %2 = call "main.torch(_: Int)"(2)
            %3 = call "main.Torch.isLit(self: &Torch)"(a0)
            branch read %3, bb4, bb5
            bb3:
            destroy %1 if held
            return move %5
            bb4:
            destroy %2 if held
            goto bb3
            bb5:
            goto bb6
            bb6:
            destroy %2 if held
            destroy %1 if held
            return move %4
            """))
    }

    @Test func `a condition destroys its temporaries before either branch`() throws {
        let source = """
            func main() { f() }
            func f() { if torch(1).isLit() { show(1) } else { show(2) } }
            """
        let found = try destructions(in: source)
        #expect(found == """
            bb0:
            %1 = call "main.torch(_: Int)"(1)
            %0 = call "main.Torch.isLit(self: &Torch)"(a0)
            destroy %1 if held
            branch read %0, bb1, bb2
            bb1:
            _ = call "main.show(_: Int)"(1)
            goto bb3
            bb2:
            _ = call "main.show(_: Int)"(2)
            goto bb3
            bb3:
            return
            """)
    }

    @Test func `a temporary in the expression that a branch ends in is destroyed at the branch's end`() throws {
        let source = """
            func main() { f(true) }
            func f(_ c: Bool) { show(if c { torch(1).id } else { 2 }) }
            """
        let found = try destructions(in: source)
        #expect(found.hasPrefix("""
            bb0:
            branch read %0, bb1, bb2
            bb1:
            %2 = call "main.torch(_: Int)"(1)
            destroy %2 if held
            goto bb3
            bb2:
            goto bb3
            bb3:
            _ = call "main.show(_: Int)"(move %1)
            return
            """))
    }

    @Test(arguments: [
        ("unsafe { let t = torch(1); consume t }", 1),
        ("unsafe { let p = Pair(a: torch(1), b: torch(2)); consume p.a }", 1),
        ("unsafe { unsafe { let t = torch(1); consume t } }", 1),
        ("unsafe { let t = torch(1); unsafe { consume t } }", 1),
        ("unsafe { let t = torch(1); if c { consume t } else { torch(2) } }", 1),
        ("unsafe { let t = torch(1); let u = torch(2); if c { consume t } else { consume u } }", 2),
        ("unsafe { let t = torch(1); when &x { .full { consume t } .empty { torch(2) } } }", 1),
        ("unsafe { let t = torch(1); unsafe { if c { consume t } else { torch(2) } } }", 1),
    ])
    func `what a block gives up of its own locals moves to a temporary before the block destroys them`(
        value: String,
        moves: Int,
    ) throws {
        let source = """
            func main() { f(true, slot()) }
            func f(_ c: Bool, _ x: Slot) { take(\(value)) }
            """
        let text = IRPrinter.text(of: try lowered("\(source)\n\(declarations)"))
        let start = try #require(text.firstRange(of: "func \"main.f(")).lowerBound
        let body = text[start...].prefix { $0 != "}" }
        #expect(body.contains("call \"main.take(_: Torch)\"(move "))
        #expect(body.matches(of: /= operand move %\d+/).count == moves)
    }

    @Test func `a branch that ends a block leaves a place outside it for the arguments after the block`() throws {
        let source = """
            func main() { f(true, torch(3)) }
            func f(_ c: Bool, _ u: Torch) {
                both(unsafe { let t = torch(1); if c { consume t } else { consume u } }, u.id)
            }
            func both(_ t: Torch, _ n: Int) { show(t.id + n) }
            """
        let found = try destructions(in: source)
        #expect(found.contains("""
            bb3:
            destroy %2 if held
            _ = call "main.both(_: Torch, _: Int)"(move *%3, move %5)
            destroy %4 if held
            destroy %1 if held
            return
            """))
    }

    @Test func `a pass of a loop destroys its element, and the loop's end those that are left`() throws {
        let source = """
            func main() { f(true) }
            func f(_ c: Bool) {
                for t in [torch(1), torch(2)] {
                    if c { break }
                    show(t.id)
                }
            }
            """
        let found = try destructions(in: source)
        #expect(found.hasPrefix("""
            bb0:
            %3 = call "main.torch(_: Int)"(1)
            %4 = call "main.torch(_: Int)"(2)
            branch read %6, bb1, bb3
            bb1:
            branch read %0, bb4, bb5
            bb2:
            destroy %2 if held
            branch read %7, bb1, bb3
            bb3:
            drop %1[%5...]
            destroy %4 if held
            destroy %3 if held
            return
            bb4:
            destroy %2 if held
            goto bb3
            bb5:
            goto bb6
            bb6:
            _ = call "main.show(_: Int)"(read %2.0)
            goto bb2
            """))
    }

    @Test func `a match keeps a temporary that it borrows until its arm ends`() throws {
        let source = """
            func main() { f() }
            func f() {
                when &slot() {
                    .full(a, _) { show(a.id) }
                    .empty {}
                }
            }
            """
        let found = try destructions(in: source)
        #expect(found == """
            bb0:
            %2 = call "main.slot()"()
            %0 = call builtin ptr(to: &Slot)(a0)
            branch read %4, bb4, bb3
            bb1:
            destroy %2 if held
            return
            bb2:
            %1 = call builtin ptr(to: &Torch)(a1)
            _ = call "main.show(_: Int)"(read *%1.0)
            goto bb1
            bb3:
            goto bb1
            bb4:
            goto bb2
            """)
    }

    @Test func `a match that owns its subject destroys the parts with no name before the arm, and the named after`()
        throws {
        let source = """
            func main() { f() }
            func f() {
                when slot() {
                    .full(a, _) { show(a.id) }
                    .empty {}
                }
            }
            """
        let found = try destructions(in: source)
        #expect(found == """
            bb0:
            %0 = call "main.slot()"()
            branch read %3, bb4, bb3
            bb1:
            return
            bb2:
            destroy %0 if held
            _ = call "main.show(_: Int)"(read %1.0)
            destroy %1 if held
            goto bb1
            bb3:
            destroy %0 if held
            goto bb1
            bb4:
            goto bb2
            """)
    }

    @Test func `a match keeps a value whole until the arm ends, where a 'deinit' needs a part that a name refers to`()
        throws {
        let source = """
            func main() { f(.dark) }
            func f(_ lamp: Lamp) {
                when consume lamp {
                    .lit(t) { show(t.id) }
                    .dark {}
                }
            }
            enum Lamp {
                case lit(Torch), dark
                deinit { show(0) }
            }
            """
        let found = try destructions(in: source)
        #expect(found == """
            bb0:
            %1 = call builtin ptr(to: &Lamp)(a0)
            branch read %5, bb4, bb3
            bb1:
            destroy %0 if held
            return
            bb2:
            %2 = call builtin ptr(to: &Torch)(a1)
            _ = call "main.show(_: Int)"(read *%2.0)
            destroy %3 if held
            goto bb1
            bb3:
            destroy %6 if held
            goto bb1
            bb4:
            goto bb2
            """)
    }

    @Test func `an enum's own 'deinit' destroys only the parts of its 'self', which a match in it takes in place`()
        throws {
        let source = """
            enum Lamp {
                case lit(Torch), dark
                deinit {
                    when consume self {
                        .lit(t) { take(consume t) }
                        .dark {}
                    }
                }
            }
            func main() { f(.dark) }
            func f(_ lamp: Lamp) { consume lamp }
            """
        let text = IRPrinter.text(of: try lowered("\(source)\n\(declarations)"))
        #expect(text.contains("destroy parts of %0 if held"))
    }

    @Test func `an assignment destroys the old value once the new one is stored, and then its temporaries`() throws {
        let source = """
            func main() { f(torch(1)) }
            func f(_ t: Torch) {
                var u = consume t
                show(u.id)
                u = torch(2)
                show(u.id)
            }
            """
        let found = try destructions(in: source)
        #expect(found == """
            bb0:
            _ = call "main.show(_: Int)"(read %1.0)
            %2 = call "main.torch(_: Int)"(2)
            displace %1 into %3
            destroy %3 if held
            destroy %2 if held
            _ = call "main.show(_: Int)"(read %1.0)
            destroy %1 if held
            destroy %0 if held
            return
            """)
    }

    @Test func `a type's own 'deinit' destroys only the parts of its 'self'`() throws {
        let source = """
            func main() { f(Lamp(torch: torch(1))) }
            func f(_ lamp: Lamp) { show(lamp.torch.id) }
            struct Lamp(var torch: Torch) { deinit { show(torch.id) } }
            """
        let text = IRPrinter.text(of: try lowered("\(source)\n\(declarations)"))
        #expect(text.contains("destroy parts of %0 if held"))
    }

    @Test func `a type with nothing to destroy has no destruction`() throws {
        let source = """
            struct Ticket(let seat: Int): ~Copyable
            func ticket() -> Ticket { Ticket(seat: 1) }
            func main() { f(ticket()) }
            func f(_ t: Ticket) {
                var u = consume t
                show(u.seat)
                u = ticket()
                show(u.seat + ticket().seat)
            }
            """
        let found = try destructions(in: source)
        #expect(!found.contains("destroy") && !found.contains("displace"))
    }
}
