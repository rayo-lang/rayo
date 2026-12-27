import Testing

@Suite("Where locals retire")
struct LocalRetirementTests {
    @Test func `a local retires after its last use`() throws {
        let source = """
            func main() {
                let x = 1
                let y = x + 2
                show(y)
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 x: Int
              let %1 y: Int
            bb0:
              declare %0
              %0 = operand 1
              declare %1
              %1 = add read %0, 2
              retire %0
              begin a0 read %1
              _ = call "main.show(_: &Int)"(a0)
              end a0
              retire %1
              return
            }
            """)
    }

    @Test(arguments: [
        ("unsafe ptr(to: mutable x)", "builtin ptr(to: mutable &Int)"),
        ("kept(mutable x)", #""main.kept(_: mutable &Int)""#),
    ])
    func `a local lent to a call that may keep its address never retires, since a pointer may reach it later`(
        lending: String, callee: String,
    ) throws {
        let source = """
            func main() {
                var x = 1
                let p = \(lending)
                unsafe { p.pointee = 5 }
                show(unsafe p.pointee)
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              var %0 x: Int
              let %1 p: *Int
              temp %2: *Int
              temp %3: *Int
            bb0:
              declare %0
              %0 = operand 1
              declare %1
              begin a0 modify %0 addressed
              %1 = call \(callee)(a0)
              end a0
              declare %2
              %2 = operand read %1
              *%2 = operand 5
              retire %2
              declare %3
              %3 = operand read %1
              retire %1
              begin a1 read *%3
              retire %3
              _ = call "main.show(_: &Int)"(a1)
              end a1
              return
            }
            """)
    }

    @Test func `a local retires after a call unless the call's body, or one it reaches, may keep its address`() throws {
        // `stash` hands C the address of `x`, and `look` hands C a pointer it is given, which isn't one to `y`.
        let source = """
            func main() {
                let x = 1
                let y = 2
                stashThrough(x)
                look(y, unsafe ptr(to: x))
            }
            func stashThrough(_ n: &Int) { stash(n) }
            func stash(_ n: &Int) { unsafe keep(ptr(to: n)) }
            func look(_ n: &Int, _ p: *Int) { unsafe keep(p) }
            extern(c) func keep(_ p: *Int)
            """
        let text = try ended(in: source)
        #expect(!text.contains("retire %0\n"))
        #expect(text.contains("retire %1\n"))
    }

    @Test func `a matched local never retires once a call may keep the address of its payload's payload`() throws {
        // `p` points into `o`, through the names that both matches lend for change.
        let source = """
            enum Inner { case value(Int), none }
            enum Outer { case inner(Inner), none }
            func main() {
                var o = Outer.inner(Inner.value(1))
                when mutable o {
                    .inner(i) {
                        when mutable i {
                            .value(n) {
                                let p = unsafe ptr(to: mutable n)
                                show(unsafe p.pointee)
                            }
                            .none {}
                        }
                    }
                    .none {}
                }
            }
            """
        let text = try ended(in: source)
        #expect(text.contains("var %0 o: Outer"))
        #expect(!text.contains("retire %0\n"))
    }

    @Test func `a local that no code uses retires just after its declaration`() throws {
        let source = """
            func main() {
                var x: Int
                let y = 1
                show(y)
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              var %0 x: Int
              let %1 y: Int
            bb0:
              declare %0
              retire %0
              declare %1
              %1 = operand 1
              begin a0 read %1
              _ = call "main.show(_: &Int)"(a0)
              end a0
              retire %1
              return
            }
            """)
    }

    @Test func `a local declared in a loop retires on each pass, and one the loop uses retires as it leaves`() throws {
        // The condition's temporary is declared in the loop's header.
        let source = """
            func main() {
                var x = 0
                while x < 3 { x += 1 }
                show(x)
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              var %0 x: Int
              temp %1: Bool
            bb0:
              declare %0
              %0 = operand 0
              goto bb1
            bb1:
              declare %1
              %1 = less read %0, 3
              branch read %1, bb2, bb3
            bb2:
              retire %1
              %0 = add read %0, 1
              goto bb1
            bb3:
              retire %1
              begin a0 read %0
              _ = call "main.show(_: &Int)"(a0)
              end a0
              retire %0
              return
            }
            """)
    }

    @Test func `a local left on the way into a block that other paths enter retires in a block on that way`() throws {
        // The loop's header goes on to the body, which uses `x`, or straight to the code after the loop, which the
        // `break` goes on to as well. So the header's way there gets a block of its own, `bb5`, that retires `x`.
        let source = """
            func main() {
                let c = true
                let x = 1
                while c {
                    show(x)
                    break
                }
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 c: Bool
              let %1 x: Int
            bb0:
              declare %0
              %0 = operand true
              declare %1
              %1 = operand 1
              goto bb1
            bb1:
              branch read %0, bb2, bb5
            bb2:
              retire %0
              begin a0 read %1
              _ = call "main.show(_: &Int)"(a0)
              end a0
              retire %1
              goto bb3
            bb3:
              return
            bb4:
              goto bb1
            bb5:
              retire %0
              retire %1
              goto bb3
            }
            """)
    }

    @Test func `a local an access reaches retires once the access ends`() throws {
        let source = """
            func main() {
                let x = 1
                let y = 2
                g(x, y)
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              let %0 x: Int
              let %1 y: Int
            bb0:
              declare %0
              %0 = operand 1
              declare %1
              %1 = operand 2
              begin a0 read %0
              begin a1 read %1
              _ = call "main.g(_: &Int, _: &Int)"(a0, a1)
              end a1
              retire %1
              end a0
              retire %0
              return
            }
            """)
    }

    @Test func `each local that a branch lends a 'ref let' retires once the 'ref let' is last used`() throws {
        // `r` names `a` or `b`, so both live until `r` is read, though `z` is made in between.
        let source = """
            func main() { f(true) }
            func f(_ c: Bool) {
                let a = 1
                let b = 2
                ref let r = if c { &a } else { &b }
                let z = 3
                g(r, z)
            }
            """
        #expect(try ended("f(_: Bool)", in: source) == """
            func "main.f(_: Bool)"(_: Bool) -> Void {
              param %0 c: Bool
              let %1 a: Int
              let %2 b: Int
              ref %3 r: Int
              let %4 z: Int
            bb0:
              declare %1
              %1 = operand 1
              declare %2
              %2 = operand 2
              declare %3
              branch read %0, bb1, bb2
            bb1:
              begin a0 read %1
              %3 = call builtin ptr(to: &Int)(a0)
              depend %3 on a0
              goto bb4
            bb2:
              begin a1 read %2
              %3 = call builtin ptr(to: &Int)(a1)
              depend %3 on a1
              goto bb5
            bb3:
              declare %4
              %4 = operand 3
              begin a2 read *%3
              retire %3
              begin a3 read %4
              _ = call "main.g(_: &Int, _: &Int)"(a2, a3)
              end a3
              retire %4
              end a2
              retire %1
              retire %2
              return
            bb4:
              end a0
              goto bb3
            bb5:
              end a1
              goto bb3
            }
            """)
    }

    @Test func `a local that no declaration starts never retires`() throws {
        // A parameter holds its argument from the start, so only the access that lends it ends.
        let source = """
            func main() {
                f(1)
            }
            func f(_ x: Int) {
                show(x)
            }
            """
        #expect(try ended("f(_: Int)", in: source) == """
            func "main.f(_: Int)"(_: Int) -> Void {
              param %0 x: Int
            bb0:
              begin a0 read %0
              _ = call "main.show(_: &Int)"(a0)
              end a0
              return
            bb1:
              return
            }
            """)
    }

    @Test func `a local that the function's return reads lives until the function returns`() throws {
        let source = """
            func main() {
                let r = f()
                show(r)
            }
            func f() -> Int {
                let x = 1
                return x
            }
            """
        #expect(try ended("f()", in: source) == """
            func "main.f()"() -> Int {
              let %0 x: Int
            bb0:
              declare %0
              %0 = operand 1
              return read %0
            bb1:
              unreachable
            }
            """)
    }
}
