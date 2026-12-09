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
