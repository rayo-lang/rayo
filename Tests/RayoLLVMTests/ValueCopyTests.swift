import RayoLLVM
import Testing

@Suite("Running an operand that copies a value from one place to another")
struct ValueCopyTests {
    @Test func `a read or a move of a scalar copies its value, and a constant stores itself`() throws {
        let source = """
            func main() {
                let x = 3
                let y = x
                let z = consume y
                let b = true
                print(x)
                print(z)
                print(b)
            }
            """
        #expect(try run(source) == .init(printed: "3\n3\ntrue\n"))
    }

    @Test func `a copy of a small struct copies each of its fields, and the copy changes apart from it`() throws {
        // `q` is a copy of `p`, then `p` changes, and `r` takes `q` by a move.
        let source = """
            func main() {
                var p = Pair(a: 1, b: 2)
                let q = copy p
                p.a = 9
                let r = consume q
                print(p.a)
                print(r.a)
                print(r.b)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "9\n1\n2\n"))
    }

    @Test func `a copy of a large struct copies each of its fields, and the copy changes apart from it`() throws {
        // `u` is a copy of `t`, then `t` changes, and `v` takes `u` by a move.
        let source = """
            func main() {
                var t = Trio(a: 1, b: 2, c: true)
                let u = copy t
                t.b = 9
                let v = consume u
                print(t.b)
                print(v.a)
                print(v.b)
                print(v.c)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "9\n1\n2\ntrue\n"))
    }

    // How a copy goes wrong depends on its size and the build, so each size runs in both.
    @Test(arguments: [Build.debug, .release], [4, 24])
    func `a large copy between pointees that partly overlap writes every value as it was before the copy`(
        build: Build,
        size: Int,
    ) throws {
        // `ints` counts from 1, then the window at its start is copied one Int further along. `shift` calls itself, so
        // a release build keeps it, and doesn't know how far apart the windows lie.
        let source = """
            func main() {
                var ints: [32 of Int] = .init(repeating: 0)
                var i: UInt = 0
                while i < 32 {
                    ints[i] = Int(i) + 1
                    i += 1
                }
                let from = unsafe ptr(to: mutable ints[0]).cast(to: Window.self)
                let to = unsafe ptr(to: mutable ints[1]).cast(to: Window.self)
                shift(from, to, after: 3)
                i = 0
                while i < 32 {
                    print(ints[i])
                    i += 1
                }
            }
            func shift(_ from: *Window, _ to: *Window, after n: Int) {
                if n > 0 {
                    shift(from, to, after: n - 1)
                    return
                }
                unsafe { to.pointee = copy from.pointee }
            }
            struct Window(var ints: [\(size) of Int])
            """
        let expected = [1] + Array(1...size) + Array((size + 2)...32)
        #expect(try run(source, in: build) == .init(printed: expected.map { "\($0)\n" }.joined()))
    }

    @Test func `a copy of a field that holds a struct copies that struct alone`() throws {
        let source = """
            func main() {
                let box = Box(pair: Pair(a: 1, b: 2), items: [3, 4, 5])
                let p = copy box.pair
                print(p.a)
                print(p.b)
            }
            """
        #expect(try run(source + programStructs) == .init(printed: "1\n2\n"))
    }
}
