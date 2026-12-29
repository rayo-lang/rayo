import Testing

/// Types that hold arrays, and functions that read them.
private let declarations = """
    struct Box(var items: [3 of Int], var count: Int)
    struct Torch(var id: Int, var hit: Hit) { deinit { show(id) } }
    func total(_ a: &[3 of Int]) -> Int { a[0] + a[1] + a[2] }
    func lend(_ n: &Int, _ m: Int) { show(n); show(m) }
    func light() -> Torch { Torch(id: 1, hit: Hit(damage: 2)) }
    """

/// The errors of a function that runs `body`, whose first line is the source's third, given two indices and a
/// condition that the compiler doesn't know.
private func errors(running body: borrowing String) throws -> [String] {
    let source = """
        func main() { f(0, 1, true) }
        func f(_ i: UInt, _ j: UInt, _ c: Bool) { _ = i; _ = j; _ = c
        \(body)
        }
        \(declarations)
        """
    return try errors(in: source)
}

struct `A value stored in an array's element` {
    @Test(arguments: [
        ("var a = [1, 2, 3]\nshow(a[i])", "a[0] = 7", "a[0] = 5\nshow(a[i])", "a[0]"),
        // Another store lies between the two.
        ("var a = [1, 2, 3]\nshow(a[i])", "a[0] = 7", "a[1] = 6\na[0] = 5\nshow(a[i])", "a[0]"),
        // Two reads go through different locals.
        ("var a = [1, 2, 3]\nshow(a[i])", "a[0] = 7", "a[0] = 5\nshow(a[i])\nshow(a[j])", "a[0]"),
        // The store is of a part of the element, and so is the read or the store that comes later.
        ("var a = [Hit(damage: 1), Hit(damage: 2)]\nshow(a[i])", "a[0].damage = 7", "a[0].damage = 5\nshow(a[i])",
         "a[0].damage"),
        ("var a = [Hit(damage: 1), Hit(damage: 2)]\nshow(a[i])", "a[0].damage = 7",
         "a[0] = Hit(damage: 5)\nshow(a[i].damage)", "a[0].damage"),
        // Only another part of the element is read.
        ("var a = [Shot(range: 1, hit: Hit(damage: 2)), Shot(range: 3, hit: Hit(damage: 4))]\nshow(a[i])",
         "a[0].range = 7", "a[0].range = 5\nshow(a[i].range)\nshow(a[i].hit)", "a[0].range"),
        // The array lies in a struct, or in another array.
        ("var s = Box(items: [1, 2, 3], count: 3)\nshow(s.items[i])\nshow(s.count)", "s.items[0] = 7",
         "s.items[0] = 5\nshow(s.items[i])", "s.items[0]"),
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[1][0] = 7", "a[1][0] = 5\nshow(a[i][j])", "a[1][0]"),
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[1][0] = 7", "a[1] = [5, 6]\nshow(a[i][j])", "a[1][0]"),
        // Stores to each element of an array replace what a store to any of them left.
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[i][0] = 7", "a[0][0] = 5\na[1][0] = 6\nshow(a[i][j])", "a"),
        ("var a = [Shot(range: 1, hit: Hit(damage: 2)), Shot(range: 3, hit: Hit(damage: 4))]\nshow(a[i])",
         "a[i].range = 7", "a[1].range = 5\na[0].range = 6\nshow(a[i])", "a"),
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[i][j] = 7",
         "a[0][1] = 5\na[1][0] = 6\na[0][0] = 7\na[1][1] = 8\nshow(a[i][j])", "a"),
        // The paths replace the same part of each element in other ways.
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[i][0] = 7",
         "if c {\na[0] = [5, 6]\na[1][0] = 7\n} else {\na[1][0] = 8\na[0][0] = 9\n}\nshow(a[i][0])", "a"),
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[1][i] = 7", "a[1][0] = 5\na[1][1] = 6\nshow(a[1][i])", "a[1]"),
        // One element is replaced whole, and the other a part at a time.
        ("var a = [Shot(range: 1, hit: Hit(damage: 2)), Shot(range: 3, hit: Hit(damage: 4))]\nshow(a[i])",
         "a[i].range = 7",
         "a[0].hit = Hit(damage: 5)\na[1] = Shot(range: 6, hit: Hit(damage: 7))\na[0].range = 8\nshow(a[i])", "a"),
        // A store to the inner element of any array leaves its value in the one that the read is of, or in none.
        ("var a = [[1, 2], [3, 4]]\nshow(a[i][j])", "a[i][1] = 7", "a[1][1] = 5\nlet b = copy a[1]\nshow(b[0])", "a"),
        // Both paths to the read replace the element.
        ("var a = [1, 2, 3]\nshow(a[i])", "a[0] = 7", "if c { a[0] = 5 } else { a[0] = 6 }\nshow(a[i])", "a[0]"),
        ("var a = [1, 2, 3]\nshow(a[i])", "a[i] = 7",
         "if c { a = [4, 5, 6] } else {\na[2] = 5\na[0] = 6\na[1] = 7\n}\nshow(a[i])", "a"),
        // Each pass of a loop replaces the element before the read.
        ("var a = [1, 2, 3]\nshow(a[i])", "a[0] = 7", "for n in 0..<3 {\na[0] = n\nshow(a[i])\n}", "a[0]"),
        // A reference reads the element.
        ("var a = [1, 2, 3]\nshow(a[i])", "a[0] = 7", "a[0] = 5\nref let n = &a[i]\nshow(n)", "a[0]"),
        ("var a = [1, 2, 3]\nshow(a[i])\nlet b = [4, 5, 6]", "a[0] = 7",
         "a[0] = 5\nref let n = if c { &a[i] } else { &b[j] }\nshow(n)", "a[0]"),
        // A call reads the element that a branch lends it once its other argument has replaced the value there.
        ("var a = [1, 2, 3]\nshow(a[i])\nlet b = 4", "a[0] = 7",
         "lend(if c { &a[i] } else { &b }, unsafe {\na[0] = 5\n1\n})", "a[0]"),
        // A 'deinit' reads the element's later value.
        ("var a = [light(), light()]", "a[0].id = 7", "a[0].id = 5\na[i] = light()\nshow(a[i].hit)", "a[0].id"),
    ])
    func `is never read where stores replace it before each read that may be of any element`(
        before: String,
        store: String,
        after: String,
        name: String,
    ) throws {
        let line = 3 + before.split(separator: "\n").count
        #expect(try errors(running: "\(before)\n\(store)\n\(after)") == [
            "\(line):1: error[E0308]: the value assigned to '\(name)' is never read",
        ])
    }

    @Test(arguments: [
        // The later stores are to other elements, or may be.
        "a[0] = 7\na[1] = 5\nshow(a[i])",
        "a[0] = 7\na[i] = 5\nshow(a[0])",
        "a[i] = 7\na[0] = 5\nshow(a[i])",
        "a[i] = 7\na[j] = 5\nshow(a[i])",
        // Only one path to the read replaces the element.
        "a[0] = 7\nif c { a[0] = 5 }\nshow(a[i])",
        "a[0] = 7\nif c { a[0] = 5 } else { a[1] = 6 }\nshow(a[i])",
        "a[0] = 7\nwhile c { a[0] = 5 }\nshow(a[i])",
        "a[i] = 7\na[2] = 5\nif c { a[0] = 6 } else { a[1] = 8 }\nshow(a[i])",
        "a[i] = 7\nif c { a[0] = 5\na[1] = 6 } else { a[1] = 5\na[2] = 6 }\nshow(a[i])",
        // Another read comes before the store that replaces the element.
        "a[0] = 7\nshow(a[j])\na[0] = 5\nshow(a[i])",
        "for n in 0..<3 {\nshow(a[i])\na[0] = n\n}",
        "a[0] = 7\nref let n = if c { &a[i] } else { &a[1] }\nshow(n)",
        // The whole array is read.
        "a[0] = 7\nlet sum = total(a)\nshow(sum)\na[0] = 5\nshow(a[i])",
        // Code may read the array through a pointer.
        "let p = unsafe ptr(to: mutable a[i])\na[0] = 7\na[0] = 5\nshow(unsafe p.pointee)",
    ])
    func `is read where some later read may reach it`(body: borrowing String) throws {
        #expect(try errors(running: "var a = [1, 2, 3]\nshow(a[i])\n\(body)") == [])
    }

    @Test func `is never read in a parameter's element either, and nor is the argument once each is replaced`() throws {
        let source = """
            func main() { f([1, 2], [3, 4], 1) }
            func f(_ a: [2 of Int], _ b: [2 of Int], _ i: UInt) {
                show(a[i])
                a[0] = 7
                a[0] = 5
                show(a[i])
                b[0] = 7
                b[1] = 5
                show(b[i])
            }
            """
        #expect(try errors(in: source) == [
            "2:27: warning[E0318]: the parameter 'b' is never read; write 'consume b' to drop it",
            "4:5: error[E0308]: the value assigned to 'a[0]' is never read",
        ])
    }

    @Test func `is followed without a visit to each of the array's other elements`() throws {
        // A check that visited each element would never end.
        let source = """
            func main() { f(1) }
            func f(_ i: UInt) {
                var a: [9223372036854775807 of Pair] = .init(repeating: Pair(left: Empty(), right: Empty()))
                look(a[i].left)
                a[0].left = Empty()
                a[0].left = Empty()
                a[9] = Pair(left: Empty(), right: Empty())
                look(a[i].left)
                look(a[i].right)
            }
            func look(_ e: &Empty) {}
            struct Pair(var left: Empty, var right: Empty)
            struct Empty
            """
        #expect(try errors(in: source) == ["5:5: error[E0308]: the value assigned to 'a[0].left' is never read"])
    }

    @Test func `is followed without a visit to each path that replaces some of the elements`() throws {
        // The paths replace 2^64 different sets of elements before the read. A check that followed each path would
        // never end.
        let stores = (0..<64).map { "if c { a[\($0)] = 5 }" }.joined(separator: "\n")
        let body = "var a: [64 of Int] = .init(repeating: 0)\n\(stores)\nshow(a[i])"
        #expect(try errors(running: body) == [])
    }

    @Test func `is followed into nested arrays without a visit to each element that may lie on the way`() throws {
        // Each read is of another part, and of one element at one of 40 levels and of any at the others. So there are
        // 2^40 ways down on which other parts are read. A check that followed each would never end.
        let depth = 40
        let type = (0..<depth).reduce("Parts") { type, _ in "[2 of \(type)]" }
        let element = String(repeating: "[0]", count: depth)
        let reads = (0..<depth).map { level in
            let index = (0..<depth).map { $0 == level ? "[0]" : "[i]" }.joined()
            return "look(a\(index).part\(level))"
        }
        let body = """
            var a = made()
            look(a\(String(repeating: "[i]", count: depth)).part0)
            a\(element).part0 = Empty()
            a\(element).part0 = Empty()
            \(reads.joined(separator: "\n"))
            }
            func look(_ e: &Empty) {}
            struct Parts(\((0..<depth).map { "var part\($0): Empty" }.joined(separator: ", ")))
            struct Empty
            func made() -> \(type) {
                while true {}
            """
        #expect(try errors(running: body) == [
            "5:1: error[E0308]: the value assigned to 'a\(element).part0' is never read",
        ])
    }
}
