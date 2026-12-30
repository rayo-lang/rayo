import RayoSemaTestSupport
import RayoSyntax
import Testing

/// Lowers a `main` that runs `body`, in a program that declares `Enemy`, of a `hp` and then an `armor`, after it,
/// which sees `prelude` in place of std's, and expects the IR's text to be the snapshot `name.ir`.
private func expectLowering(
    withEnemy body: String, toMatch name: String, seeing prelude: ParsedFile = emptyPrelude,
) throws {
    let source = "func main() {\n\(body)\n}\nstruct Enemy(var hp: Int, let armor: Int)"
    try expectLowering(of: source, toMatch: name, seeing: prelude)
}

/// Lowers a `main` that runs `body`, in a program that declares a `Shot` of a `range` and a `Hit`, and the `Hit` of a
/// `damage`, after it, which sees `prelude` in place of std's, and expects the IR's text to be the snapshot
/// `name.ir`.
private func expectLowering(
    withShot body: String, toMatch name: String, seeing prelude: ParsedFile = emptyPrelude,
) throws {
    let structs = "struct Shot(let range: Int, var hit: Hit)\nstruct Hit(var damage: Int)"
    try expectLowering(of: "func main() {\n\(body)\n}\n\(structs)", toMatch: name, seeing: prelude)
}

@Suite("Lowering structs")
struct StructLoweringTests {
    @Test func `a struct's value is a call of its primary initializer, which takes a local moved with 'consume'`()
        throws {
        try expectLowering(withShot: "let h = Hit(damage: 7)\nlet s = Shot(range: 4, hit: consume h)",
                           toMatch: "struct-value")
    }

    @Test func `a static function is named after its struct, and a call through the struct reaches it`() throws {
        let source = """
            func main() {
                let e = Enemy.grunt()
                _ = consume e
            }
            struct Enemy(var hp: Int) {
                static func grunt() -> Self { Enemy(hp: 10) }
            }
            """
        try expectLowering(of: source, toMatch: "static-function")
    }

    @Test func `an 'init' returns its 'self' at each end, and destroys the value that a later one replaces`() throws {
        let source = """
            func main() {
                _ = Torch(near: 4)
            }
            struct Torch(let id: Int) {
                init(near id: Int) {
                    if id == 0 {
                        self.init(id: 1)
                        return print(id)
                    }
                    self.init(id: id + 1)
                    self = Torch(id: 9)
                }
                deinit { print(id) }
            }
            """
        try expectLowering(of: source, toMatch: "initializer", seeing: standInPrelude)
    }

    @Test func `a field used as an operand is read where it lies in its local`() throws {
        let body = "let e = Enemy(hp: 1, armor: 2)\nprint(-e.armor)\nprint(e.hp)"
        try expectLowering(withEnemy: body, toMatch: "field-read", seeing: standInPrelude)
    }

    @Test func `a copy of a field reads it where it lies, and leaves its struct whole`() throws {
        let body = "let e = Enemy(hp: 1, armor: 2)\nlet a = copy e.armor\nprint(a + e.hp)"
        try expectLowering(withEnemy: body, toMatch: "field-copy", seeing: standInPrelude)
    }

    @Test func `a field that a statement takes is moved out of where it lies, in its local or in a temporary`() throws {
        let body = """
            let s = Shot(range: 4, hit: Hit(damage: 7))
            let h = consume s.hit
            _ = Shot(range: 1, hit: Hit(damage: 2)).hit
            """
        try expectLowering(withShot: body, toMatch: "field-move")
    }

    @Test
    func `an initializer takes a field moved out of its local with 'consume', and the temporary a 'copy' of one makes`()
        throws {
        let body = "let s = Shot(range: 4, hit: Hit(damage: 7))\nlet t = Shot(range: copy s.range, hit: consume s.hit)"
        try expectLowering(withShot: body, toMatch: "field-argument")
    }

    @Test func `a field of a value that no local holds is read from a temporary that holds the value`() throws {
        try expectLowering(withEnemy: "print(Enemy(hp: 1, armor: 2).hp)", toMatch: "field-of-temporary",
                           seeing: standInPrelude)
    }

    @Test func `an assignment to a field computes its value into the field's place, and a compound one reads it there`()
        throws {
        let body = "var e = Enemy(hp: 1, armor: 2)\ne.hp = 3\ne.hp -= e.armor\nprint(e.hp)"
        try expectLowering(withEnemy: body, toMatch: "field-assignment", seeing: standInPrelude)
    }

    @Test func `an assignment to a field inside a field computes its value into the place its fields lead to`() throws {
        let body = "var s = Shot(range: 4, hit: Hit(damage: 7))\ns.hit.damage = 9\nprint(s.range)\nprint(s.hit.damage)"
        try expectLowering(withShot: body, toMatch: "nested-field-assignment", seeing: standInPrelude)
    }

    @Test func `an array literal makes an array of its elements, in order, moving a local written with 'consume'`()
        throws {
        let body = "let e = Enemy(hp: 1, armor: 2)\nlet a = [consume e, Enemy(hp: 3, armor: 4)]\nlet b = [[1], [2]]"
        try expectLowering(withEnemy: body, toMatch: "array-literal")
    }

    @Test func `.init(repeating:) fills an array with copies of a value it reads, so a local it names keeps its value`()
        throws {
        let body = "let e = Enemy(hp: 1, armor: 2)\nlet a: [3 of Enemy] = .init(repeating: e)\n"
            + "let b: [2 of [1 of Int]] = .init(repeating: .init(repeating: 5))\n"
            + "let c: [0 of Enemy] = .init(repeating: e)"
        try expectLowering(withEnemy: body, toMatch: "filled-array")
    }

    @Test func `a struct made inside another is computed into a temporary, and a field is read through its fields`()
        throws {
        try expectLowering(withShot: "let s = Shot(range: 4, hit: Hit(damage: 7))\nprint(s.hit.damage)",
                           toMatch: "nested-struct", seeing: standInPrelude)
    }
}
