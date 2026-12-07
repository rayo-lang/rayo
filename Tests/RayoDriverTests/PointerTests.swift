import Testing
import RayoDriver

struct PointerTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `a store through the pointer that 'ptr(to: mutable x)' gives changes 'x'`(mode: [String]) {
        let source = "func main() {\nvar x = 1\nunsafe {\nlet p = ptr(to: mutable x)\np.pointee = 5\n}\nprint(x)\n}"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "5\n", errors: ""))
    }

    // `x` comes from a parameter, so a release build can't fold the reads away.
    @Test(arguments: [["--debug"], ["--release"]])
    func `'ptr(to: x)' reads 'x' through its 'pointee', and gives an 'unsafe' block its value`(mode: [String]) {
        let source = """
            func main() {
                show(4)
            }
            func show(_ x: Int) {
                print(unsafe ptr(to: x).pointee)
                let v = unsafe {
                    let p = ptr(to: x)
                    p.pointee + 1
                }
                print(v)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "4\n5\n", errors: ""))
    }

    // `x` is in use only through its pointer after `ptr(to:)`, and a store to it is read only through one.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a local whose address a call takes lives on for its pointer`(mode: [String]) {
        let source = """
            func main() {
                var x = 1
                var y = 2
                unsafe {
                    let p = ptr(to: mutable x)
                    p.pointee = 5
                    print(p.pointee)
                    let q = ptr(to: y)
                    y = 3
                    print(q.pointee)
                }
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "5\n3\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a pointer is a parameter, a result, a field and an element, and each copies it implicitly`(mode: [String]) {
        let source = """
            struct Holder(let p: *Int)
            func bump(_ p: *Int) -> *Int {
                unsafe {
                    p.pointee += 1
                }
                return p
            }
            func main() {
                var x = 1
                let p = unsafe ptr(to: mutable x)
                let q = bump(p)
                let h = Holder(p: q)
                let a = [p, h.p]
                unsafe {
                    a[1].pointee += 10
                    h.p.pointee += 100
                }
                print(x)
                print(unsafe { a[0].pointee + q.pointee })
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "112\n224\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a pointer to an element changes it, and lends it to a parameter, through a 'let'`(mode: [String]) {
        let source = """
            struct Enemy(var hp: Int)
            func heal(_ e: mutable &Enemy) {
                e.hp += 1
            }
            func show(_ e: &Enemy) {
                print(e.hp)
            }
            func main() {
                var party = [Enemy(hp: 10), Enemy(hp: 20)]
                unsafe {
                    let p = ptr(to: mutable party[1])
                    p.pointee.hp -= 5
                    heal(mutable p.pointee)
                    show(p.pointee)
                    let c = copy p.pointee
                    show(c)
                }
                print(party[1].hp)
                print(party[0].hp)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "16\n16\n16\n10\n", errors: ""))
    }

    // A `mutable &` argument is the caller's own place, so the address its callee keeps is the place's own address.
    @Test(arguments: [["--debug"], ["--release"]])
    func `the address of a place a function keeps from a 'mutable' argument is the place's own`(mode: [String]) {
        let source = """
            func addrMut(_ x: mutable &Int) -> *Int {
                return unsafe { ptr(to: mutable x) }
            }
            func main() {
                var m = 1
                let pm = addrMut(mutable m)
                print(pm == unsafe { ptr(to: m) })
                unsafe { pm.pointee = 9 }
                print(m)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "true\n9\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `a pointer to a pointer reaches the value through two 'pointee's`(mode: [String]) {
        let source = """
            func main() {
                var x = 1
                unsafe {
                    let p = ptr(to: mutable x)
                    let pp: **Int = ptr(to: p)
                    pp.pointee.pointee = 7
                    print(pp.pointee.pointee + 1)
                }
                print(x)
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "8\n7\n", errors: ""))
    }

    // Each value is built from reads through a pointer to the place it then goes to, so the reads come before any part
    // of it is written there.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a value read through a pointer to the place it goes to is read whole before it is written`(mode: [String]) {
        let source = """
            struct Pair(var a: Int, var b: Int)
            func swapped(_ p: *[8 of Int]) -> [8 of Int] {
                return unsafe [
                    p.pointee[1], p.pointee[0], p.pointee[3], p.pointee[2],
                    p.pointee[5], p.pointee[4], p.pointee[7], p.pointee[6],
                ]
            }
            func main() {
                var x = [1, 2, 3, 4, 5, 6, 7, 8]
                let p = unsafe ptr(to: mutable x)
                x = swapped(p)
                print(x[0] * 100 + x[1] * 10 + x[6])
                var s = Pair(a: 1, b: 2)
                let q = unsafe ptr(to: mutable s)
                s = unsafe Pair(a: q.pointee.b, b: q.pointee.a)
                print(s.a * 10 + s.b)
                var y = [1, 2]
                let r = unsafe ptr(to: mutable y)
                y = unsafe [r.pointee[1], r.pointee[0]]
                print(y[0] * 10 + y[1])
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "218\n21\n21\n", errors: ""))
    }

    // `leak` gives back the address of the place it is lent, so `x` and `a` are reached through pointers after the
    // calls that lend them: `x` is assigned after its last use, and `a` is in use only through its pointer.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a place lent to a function that may keep its address lives on, and its stores are read`(mode: [String]) {
        let source = """
            func leak(_ e: mutable &Int) -> *Int {
                return unsafe ptr(to: mutable e)
            }
            func leakFirst(_ a: mutable &[2 of Int]) -> *[2 of Int] {
                return unsafe ptr(to: mutable a)
            }
            func main() {
                var x = 1
                let p = leak(mutable x)
                x = 7
                print(unsafe p.pointee)
                var a = [1, 2]
                let q = leakFirst(mutable a)
                unsafe {
                    q.pointee[0] = 5
                    print(q.pointee[0] + q.pointee[1])
                }
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "7\n7\n", errors: ""))
    }
}

struct PointerOperationTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `two pointers to one place are equal, and pointers to two elements aren't`(mode: [String]) {
        let source = """
            func main() {
                var a: [8 of Int32] = .init(repeating: 0)
                let p = unsafe ptr(to: mutable a[0])
                let q = unsafe ptr(to: a[0])
                let r = unsafe ptr(to: a[1])
                print(p == q)
                print(p != q)
                print(p != r)
                print(p == r)
            }
            """
        let printed = "true\nfalse\ntrue\nfalse\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: printed, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'advanced(by:)' moves a pointer by whole elements, either way, and reaches the element there`(
        mode: [String],
    ) {
        let source = """
            func main() {
                var a: [8 of Int32] = .init(repeating: 0)
                a[3] = 30
                let p = unsafe ptr(to: mutable a[0])
                print(Int(unsafe p.advanced(by: 3).pointee))
                unsafe {
                    p.advanced(by: 2).pointee = 20
                    p.advanced(by: 7).pointee += 70
                    print(p.advanced(by: 4).advanced(by: -1) == p.advanced(by: 3))
                    print(p.advanced(by: 4) == p.advanced(by: 3))
                }
                print(Int(a[2] + a[7]))
            }
            """
        let printed = "30\ntrue\nfalse\n90\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: printed, errors: ""))
    }

    // Every platform the tests run on is little-endian, so an integer's lowest byte lies first.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a pointer cast to bytes reads and writes an integer's bytes, lowest first`(mode: [String]) {
        let source = """
            func main() {
                let n: UInt32 = 0x01020304
                var m: UInt32 = 0
                unsafe {
                    let bytes = ptr(to: n).cast(to: UInt8.self)
                    print(Int(bytes.pointee))
                    print(Int(bytes.advanced(by: 1).pointee))
                    print(Int(bytes.advanced(by: 2).pointee))
                    print(Int(bytes.advanced(by: 3).pointee))
                    ptr(to: mutable m).cast(to: UInt8.self).advanced(by: 1).pointee = 2
                }
                print(Int(m))
            }
            """
        let printed = "4\n3\n2\n1\n512\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: printed, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'distance(to:)' counts the elements from one pointer to another, either way`(mode: [String]) {
        let source = """
            func main() {
                var a: [8 of Int32] = .init(repeating: 0)
                let p = unsafe ptr(to: mutable a[0])
                let q = unsafe p.advanced(by: 6)
                print(p.distance(to: q))
                print(q.distance(to: p))
                print(p.distance(to: p))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "6\n-6\n0\n", errors: ""))
    }

    // `q` lies 3 bytes past `a[1]`, short of a whole Int32 either way.
    @Test(arguments: [["--debug"], ["--release"]])
    func `a distance that isn't a whole number of elements rounds toward zero`(mode: [String]) {
        let source = """
            func main() {
                var a: [4 of Int32] = .init(repeating: 0)
                let p = unsafe ptr(to: mutable a[1])
                let q = unsafe p.cast(to: UInt8.self).advanced(by: 3).cast(to: Int32.self)
                print(p.distance(to: q))
                print(q.distance(to: p))
                print(unsafe p.advanced(by: -1).distance(to: q))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "0\n0\n1\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'p[i]' is the element 'i' further on, which is read, written, compound-assigned and lent`(mode: [String]) {
        let source = """
            func bump(_ x: mutable &Int32) {
                x += 1
            }
            func show(_ x: &Int32) {
                print(Int(x))
            }
            func main() {
                var a: [8 of Int32] = .init(repeating: 0)
                let p = unsafe ptr(to: mutable a[0])
                let i: UInt = 6
                unsafe {
                    p[5] = 7
                    p[i] = p[5] * 2
                    p[i] += 1
                    bump(mutable p[2])
                    show(p[6])
                }
                print(Int(a[5]))
                print(Int(a[2]))
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "15\n7\n1\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `an element of a pointer to a struct is a whole struct further on, whose fields change in place`(
        mode: [String],
    ) {
        let source = """
            struct Enemy(var hp: Int, var alive: Bool)
            func main() {
                var party = [Enemy(hp: 10, alive: true), Enemy(hp: 20, alive: true), Enemy(hp: 30, alive: true)]
                let p = unsafe ptr(to: mutable party[0])
                unsafe {
                    p[2].hp -= 5
                    p[1].alive = false
                    print(p.advanced(by: 2).pointee.hp)
                }
                print(party[2].hp)
                print(party[1].alive)
                print(party[0].alive)
            }
            """
        let printed = "25\n25\nfalse\ntrue\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: printed, errors: ""))
    }

    // `p[i]` is `p.advanced(by: Int(i)).pointee`, so an index past `Int.max` converts as `Int(i)` does: a debug build
    // panics, and a release build keeps its bits, -1 here.
    @Test func `an index that no Int holds panics in a debug build, and wraps in a release build`() {
        let source = """
            func main() {
                var a = [1, 2]
                let p = unsafe ptr(to: mutable a[1])
                let i: UInt = 18446744073709551615
                print(unsafe p[i])
            }
            """
        #expect(panic(in: run(source, options: ["--debug"])) == Panic(reason: "integer overflow"))
        #expect(run(source, options: ["--release"]) == CommandResult(exitCode: 0, output: "1\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `'distance(to:)', '==', '!=' and 'cast(to:)' build outside 'unsafe'`(mode: [String]) {
        let source = """
            func main() {
                var a = [1, 2, 3]
                let p = unsafe ptr(to: mutable a[0])
                let q = unsafe ptr(to: a[2])
                let bytes = p.cast(to: UInt8.self)
                print(p.distance(to: q))
                print(p == q)
                print(p != q)
                print(bytes.cast(to: Int.self) == p)
            }
            """
        let printed = "2\nfalse\ntrue\ntrue\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: printed, errors: ""))
    }

    @Test(arguments: [
        ("print(p[1])", "4:7: error[E0403]: 'p[1]' needs 'unsafe'"),
        ("let q = p.advanced(by: 1)\nprint(q == p)", "4:9: error[E0403]: 'advanced(by:)' needs 'unsafe'"),
    ])
    func `an element of a pointer, or 'advanced(by:)', outside 'unsafe' fails to build`(body: String, error: String) {
        let source = "func main() {\nvar a = [1, 2]\nlet p = unsafe ptr(to: mutable a[0])\n\(body)\n}"
        let fix = "; write 'unsafe' before it, or put it in an 'unsafe' block"
        #expect(run(source) == CommandResult(exitCode: 1, output: "", errors: "main.rayo:\(error)\(fix)\n"))
    }
}
