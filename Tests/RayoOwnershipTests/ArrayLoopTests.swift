import Testing

/// A struct that holds an array beside another field, and a function that makes an array.
private let declarations = """
    struct World(var shots: [2 of Shot], var score: Int)
    func makeShots() -> [2 of Shot] { [Shot(range: 1, hit: Hit(damage: 2)), Shot(range: 3, hit: Hit(damage: 4))] }
    func take(_ s: Shot) { show(s) }
    """

/// The errors of a `main` that makes `shots`, changes it, and runs `body`, whose first line is the source's fourth.
private func errors(aroundShots body: borrowing String) throws -> [String] {
    try errors(in: "func main() {\nvar shots = makeShots()\nshots[0].range = 5\n\(body)\n}\n\(declarations)")
}

/// How long a loop borrows the array it goes over, and what it moves.
struct ArrayLoopTests {
    @Test(arguments: ["&shots", "mutable shots", "consume shots", "copy shots"])
    func `a loop's name that no code reads is an unread value, and '_' isn't, under each mark`(subject: String) throws {
        let unread = try errors(aroundShots: "for e in \(subject) {}\nshots = makeShots()\nshow(shots[0])")
        #expect(unread == ["4:5: error[E0308]: the value assigned to 'e' is never read"])
        #expect(try errors(aroundShots: "for _ in \(subject) {}\nshots = makeShots()\nshow(shots[0])") == [])
    }

    @Test(arguments: ["&shots", "mutable shots", "consume shots", "copy shots", "makeShots()"])
    func `an array that a loop goes over counts as read where a pass never ends`(subject: String) throws {
        #expect(try errors(aroundShots: "show(shots[0])\nfor _ in \(subject) { while true {} }") == [])
    }

    @Test(arguments: ["_", "e"], [
        "while true { shots[0].range += 1 }",
        "shots[0].range += 1\nwhile true {}",
        "while true { while true { shots[0].range += 1 } }",
        "for _ in 0..<2 { while true { shots[0].range += 1 } }",
        "for _ in [1, 2] { while true { shots[0].range += 1 } }",
        "while true { if shots[0].range > 9 { while true { shots[0].range += 1 } } else { break } }",
    ])
    func `an array that a loop reads can't change in a pass that never ends`(name: String, body: String) throws {
        // Read the element before the pass stops ending, so that only the loop still borrows the array.
        let read = name == "e" ? "show(e)" : ""
        let reported = try errors(aroundShots: "for \(name) in &shots {\n\(read)\n\(body)\n}")
        #expect(reported.count == 2)
        #expect(reported.first?.hasSuffix(
            "error[E0313]: 'shots[0].range' can't change while 'shots' is borrowed",
        ) == true)
        #expect(reported.last == "4:10: note: borrowed here")
    }

    @Test(arguments: ["_", "e"])
    func `an array that a loop changes can't be used in a pass that never ends`(name: String) throws {
        let change = name == "e" ? "e.range = 1" : ""
        let body = "for \(name) in mutable shots {\n\(change)\nwhile true { show(shots[0]) }\n}"
        #expect(try errors(aroundShots: body) == [
            "6:19: error[E0312]: 'shots[0]' can't be used while 'shots' is mutably borrowed",
            "4:10: note: mutably borrowed here",
        ])
    }

    @Test(arguments: ["&", "mutable "])
    func `the elements that nested loops lend may be used in a pass that never ends`(mark: String) throws {
        let use = mark == "&" ? "show(n)" : "n += 1; show(n)"
        let body = """
            var grid = [[1, 2], [3, 4]]
            grid[0][0] = 5
            for row in \(mark)grid {
                for n in \(mark)row { while true { \(use) } }
            }
            """
        #expect(try errors(aroundShots: "show(shots[0])\n\(body)") == [])
    }

    @Test(arguments: [
        "show(e)\nshots[0].range = 1",
        "show(e)\nshots[0].range = 1; break",
        "show(e)\nshots[0].range = 1; return",
        "show(e)\nshots[0].range = 1; continue",
    ])
    func `an array that a loop reads can't change until the loop ends`(body: String) throws {
        #expect(try errors(aroundShots: "for e in &shots {\n\(body)\n}") == [
            "6:1: error[E0313]: 'shots[0].range' can't change while 'shots' is borrowed",
            "4:10: note: borrowed here",
        ])
    }

    @Test(arguments: ["&shots", "mutable shots"])
    func `an array that a loop lends stays borrowed where the loop names no element`(subject: String) throws {
        let reported = try errors(aroundShots: "for _ in \(subject) {\nshots = makeShots()\nbreak\n}")
        #expect(reported.count == 2)
        #expect(reported.first?.hasPrefix("5:1: error[") == true)
        #expect(reported.last?.hasPrefix("4:10: note: ") == true)
    }

    @Test func `an array that a loop reads may be read in it`() throws {
        #expect(try errors(aroundShots: "for e in &shots {\nshow(e)\nshow(shots[0])\n}") == [])
    }

    @Test func `an array that a loop changes can't be used in it, even at another element`() throws {
        #expect(try errors(aroundShots: "for e in mutable shots {\ne.range = 1\nshow(shots[0])\n}") == [
            "6:6: error[E0312]: 'shots[0]' can't be used while 'shots' is mutably borrowed",
            "4:10: note: mutably borrowed here",
        ])
    }

    @Test func `a loop over a field leaves the fields beside it free`() throws {
        let body = """
            var world = World(shots: consume shots, score: 0)
            for e in mutable world.shots {
                e.range += 1
                world.score += e.range
            }
            show(world.score)
            """
        #expect(try errors(aroundShots: body) == [])
    }

    @Test func `an array is free once the loop over it ends`() throws {
        let body = """
            for e in mutable shots { e.range = 1; break }
            for e in &shots { show(e) }
            shots[0].range = 2
            show(shots[0])
            """
        #expect(try errors(aroundShots: body) == [])
    }

    @Test(arguments: ["take(consume e)", "take(consume e); break"])
    func `an array that a loop consumes has no value after it, however the loop ends`(body: String) throws {
        #expect(try errors(aroundShots: "for e in consume shots { \(body) }\nshow(shots[0])") == [
            "5:6: error[E0302]: 'shots' was moved",
            "4:10: note: moved here",
        ])
    }

    @Test func `an owned array and its counter live until the path out of the loop drops the elements left`() throws {
        let source = """
            func main() {
                for n in [1, 2] {
                    if n == 1 { return }
                    show(n)
                }
            }
            """
        #expect(try ended(in: source) == """
            func "main.main()"() -> Void {
              temp %0: [2 of Int]
              part %1 n: Int
              temp %2: UInt
              temp %3: Bool
              temp %4: Bool
              temp %5: Bool
            bb0:
              declare %0
              %0 = array of Int(1, 2)
              declare %2
              %2 = operand UInt 0
              declare %3
              %3 = less read %2, UInt 2
              branch read %3, bb8, bb9
            bb1:
              declare %1
              %1 = move_next %0[%2...]
              declare %4
              %4 = equal read %1, 1
              branch read %4, bb4, bb5
            bb2:
              declare %5
              %5 = less read %2, UInt 2
              branch read %5, bb10, bb11
            bb3:
              drop %0[%2...]
              retire %0
              retire %2
              return
            bb4:
              retire %1
              retire %4
              drop %0[%2...]
              retire %0
              retire %2
              return
            bb5:
              retire %4
              goto bb6
            bb6:
              begin a0 read %1
              _ = call "main.show(_: &Int)"(a0)
              end a0
              retire %1
              goto bb2
            bb7:
              goto bb6
            bb8:
              retire %3
              goto bb1
            bb9:
              retire %3
              goto bb3
            bb10:
              retire %5
              goto bb1
            bb11:
              retire %5
              goto bb3
            }
            """)
    }

    @Test(arguments: ["&shots", "mutable shots"])
    func `an element that a loop lends can't be moved`(subject: String) throws {
        #expect(try errors(aroundShots: "for e in \(subject) { take(consume e) }") == [
            "4:\(subject.count + 18): error[E0316]: can't move 'e', which refers to a place; "
                + "write 'copy' before it to take a copy",
        ])
    }

    @Test func `a loop's name may be returned in part, though the loop holds its array for change`() throws {
        let source = """
            func main() {
                let range = first(makeShots())
                show(range)
            }
            func first(_ s: [2 of Shot]) -> Int {
                var shots = consume s
                for e in mutable shots {
                    e.range += 1
                    if e.range > 1 { return e.range }
                }
                return 0
            }
            \(declarations)
            """
        #expect(try errors(in: source) == [])
    }

    @Test(arguments: ["&e", "mutable e"], ["return 5", "return n", "break", "continue"])
    func `a jump out of a guard leaves the match before the loop around it`(subject: String, jump: String) throws {
        // The outer loop's name is lent again by the inner one, and the inner one's by the match.
        let source = """
            enum Event { case hit(Int), none }
            func main() {
                var events = [[Event.hit(1), .none], [.none, .hit(2)]]
                let n = first(mutable events)
                show(n)
            }
            func first(_ events: mutable &[2 of [2 of Event]]) -> Int {
                for row in mutable events {
                    for e in mutable row {
                        when \(subject) {
                            .hit(n) where if n == 1 { \(jump) } else { true } { show(n) }
                            .hit(_) {}
                            .none {}
                        }
                    }
                }
                return 0
            }
            """
        #expect(try errors(in: source) == [])
    }

    @Test func `a loop inside another changes the elements of the one around`() throws {
        let body = """
            var grid = [[1, 2], [3, 4]]
            for row in mutable grid {
                for n in mutable row { n *= 2 }
            }
            show(grid[0][0])
            """
        #expect(try errors(aroundShots: "\(body)\nshow(shots[0])") == [])
    }
}

/// What a loop's `consume` can't move out of.
struct ArrayLoopMoveTests {
    @Test(arguments: [
        ("_ a: [2 of [2 of Int]]", "[[1, 2], [3, 4]]", "a[0]", "E0315", "an element out of 'a'"),
        ("_ a: &[2 of Int]", "a", "a", "E0301", "the borrowed parameter 'a'"),
        ("_ a: mutable &[2 of Int]", "mutable a", "a", "E0301", "the borrowed parameter 'a'"),
        ("_ p: *[2 of Int]", "ptr(to: a)", "p.pointee", "E0319", "a value out of the place a pointer points to"),
    ])
    func `an array that the function doesn't own whole can't be consumed`(
        parameter: String,
        argument: String,
        subject: String,
        code: String,
        unmovable: String,
    ) throws {
        // Read and change the local, whether or not the call takes it.
        let source = """
            func main() {
                var a = [1, 2]
                a[0] = 3
                unsafe { f(\(argument)) }
                show(a[0])
                show(a[1])
            }
            func f(\(parameter)) {
                unsafe { for n in consume \(subject) { show(n) } }
            }
            """
        #expect(try errors(in: source) == [
            "9:23: error[\(code)]: can't move \(unmovable); write 'copy' before it to take a copy",
        ])
    }

    @Test(arguments: ["func", "mutating func"])
    func `an array of a 'self' that the method borrows can't be consumed`(introducer: String) throws {
        let source = """
            func main() {
                var line = Line(row: [1, 2])
                line.row[0] = 3
                line.drain()
                show(line.row[1])
            }
            struct Line(var row: [2 of Int]) {
                \(introducer) drain() {
                    for n in consume self.row { show(n) }
                }
            }
            """
        #expect(try errors(in: source) == [
            "9:18: error[E0311]: can't move 'self.row' out of the borrowed parameter 'self'; "
                + "write 'copy' before it to take a copy",
        ])
    }
}
