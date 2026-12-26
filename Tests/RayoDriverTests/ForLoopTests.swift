import Testing

private let modes = [["--debug"], ["--release"]]

/// What running `body`, as `main`'s, beside `declarations`, prints, in the build `mode` names.
private func output(of body: String, beside declarations: String = "", mode: [String]) -> CommandResult {
    run("func main() {\n\(body)\n}\n\(declarations)", options: mode)
}

/// A run that ends with 0 and prints `lines`, one to a line.
private func printing(_ lines: [Int]) -> CommandResult {
    CommandResult(exitCode: 0, output: lines.map { "\($0)\n" }.joined(), errors: "")
}

struct RangeLoopTests {
    @Test(arguments: modes)
    func `a loop goes over a range's integers in order, with its upper bound where the range is closed`(
        mode: [String],
    ) {
        let body = "for i in 0..<4 { print(i) }\nfor i in 1...4 { print(i * 10) }\nfor i in -2..<0 { print(i) }"
        #expect(output(of: body, mode: mode) == printing([0, 1, 2, 3, 10, 20, 30, 40, -2, -1]))
    }

    @Test(arguments: modes)
    func `a range whose lower bound is past its upper one runs no pass, and one that holds one integer runs one`(
        mode: [String],
    ) {
        let declarations = """
            func halfOpen(_ low: Int, _ high: Int) {
                for i in low..<high { print(i) }
            }
            func closed(_ low: Int, _ high: Int) {
                for i in low...high { print(i) }
            }
            """
        let body = "halfOpen(0, 0)\nhalfOpen(3, 1)\nclosed(1, 0)\nprint(9)\nclosed(2, 2)"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([9, 2]))
    }

    @Test(arguments: modes)
    func `a loop reaches the greatest value of its type and ends, and one from the least value starts there`(
        mode: [String],
    ) {
        let body = """
            var passes = 0
            let top: UInt8 = 255
            for _ in 0...top { passes += 1 }
            print(passes)
            let high: Int8 = 127
            for i in 126...high { print(Int(i)) }
            let bottom: Int8 = -128
            for i in bottom..<-126 { print(Int(i)) }
            for i in 9223372036854775806...9223372036854775807 { print(i - 9223372036854775800) }
            for i in -9223372036854775808..<-9223372036854775806 { print(i + 9223372036854775807) }
            let most: UInt = 18446744073709551615
            for i in 18446744073709551614...most { print(i - 18446744073709551610) }
            """
        #expect(output(of: body, mode: mode) == printing([256, 126, 127, -128, -127, 6, 7, -1, 0, 4, 5]))
    }

    @Test(arguments: modes)
    func `each bound is evaluated once, the lower first, and a change in the body changes no pass`(mode: [String]) {
        let body = """
            for i in bound(1)..<bound(3) { print(i) }
            var n = 2
            for i in 0..<n + 1 {
                n = 0
                print(i + n)
            }
            """
        let declarations = "func bound(_ n: Int) -> Int {\nprint(n * 100)\nreturn n\n}"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([100, 300, 1, 2, 0, 1, 2]))
    }

    @Test(arguments: modes)
    func `the lower bound is read before the upper one changes the place it was read from`(mode: [String]) {
        let body = "var n = 1\nfor i in n...grown(mutable n) { print(i) }"
        let declarations = "func grown(_ n: mutable &Int) -> Int {\nn += 2\nreturn n\n}"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([1, 2, 3]))
    }

    @Test(arguments: modes)
    func `a 'where' skips the passes it fails for, and 'continue' and 'break' act on the innermost loop`(
        mode: [String],
    ) {
        let body = """
            for i in 0...6 where i % 2 == 0 {
                if i == 2 { continue }
                print(i)
            }
            for i in 0..<3 {
                for j in 0..<5 {
                    if j == 1 { continue }
                    if j == 3 { break }
                    print(i * 10 + j)
                }
            }
            print(firstPair(over: 5))
            """
        let declarations = """
            func firstPair(over limit: Int) -> Int {
                for i in 0..<9 {
                    for j in 0...9 where i + j > limit { return i * 100 + j }
                }
                return -1
            }
            """
        let expected = [0, 4, 6, 0, 2, 10, 12, 20, 22, 6]
        #expect(output(of: body, beside: declarations, mode: mode) == printing(expected))
    }
}

struct ArrayLoopTests {
    /// The struct whose arrays the loops go over, and functions that make, change and show them.
    private let declarations = """
        struct Enemy(var hp: Int, let armor: Int) {
            mutating func takeHit(_ damage: Int) { hp -= damage }
        }
        func makeEnemies() -> [3 of Enemy] {
            print(100)
            return [Enemy(hp: 10, armor: 1), Enemy(hp: 20, armor: 2), Enemy(hp: 30, armor: 3)]
        }
        func heal(_ e: mutable &Enemy) { e.hp += 5 }
        func spend(_ e: Enemy) { print(e.hp + e.armor) }
        func show(_ enemies: &[3 of Enemy]) {
            for e in &enemies { print(e.hp) }
        }
        """

    @Test(arguments: modes)
    func `a loop over a '&' reads each element, first to last, and leaves the array usable`(mode: [String]) {
        let body = "let enemies = makeEnemies()\nfor e in &enemies { print(e.hp + e.armor) }\nprint(enemies[2].hp)"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([100, 11, 22, 33, 30]))
    }

    @Test(arguments: modes)
    func `a loop over a 'mutable' changes each element in place`(mode: [String]) {
        let body = """
            var enemies = makeEnemies()
            for e in mutable enemies { e.hp -= 1 }
            show(enemies)
            for e in mutable enemies { e.takeHit(5) }
            show(enemies)
            for e in mutable enemies { heal(mutable e) }
            show(enemies)
            for e in mutable enemies { e = Enemy(hp: e.hp * 2, armor: 0) }
            show(enemies)
            var counts = [1, 2, 3]
            for n in mutable counts { n *= 2 }
            for n in &counts { print(n) }
            """
        let expected = [100, 9, 19, 29, 4, 14, 24, 9, 19, 29, 18, 38, 58, 2, 4, 6]
        #expect(output(of: body, beside: declarations, mode: mode) == printing(expected))
    }

    @Test(arguments: modes)
    func `a loop over a 'consume' owns each element, which its body changes and moves`(mode: [String]) {
        let body = "let enemies = makeEnemies()\nfor e in consume enemies {\ne.hp += 1\nspend(consume e)\n}"
        #expect(output(of: body, beside: declarations, mode: mode) == printing([100, 12, 23, 34]))
    }

    @Test(arguments: modes)
    func `a loop over a value evaluates it once, and owns each element`(mode: [String]) {
        let body = """
            for e in makeEnemies() {
                e.hp += 1
                print(e.hp)
            }
            let enemies = makeEnemies()
            for e in copy enemies {
                e.hp -= 10
                print(e.hp)
            }
            show(enemies)
            for n in [3, 1, 2] { print(n) }
            """
        let expected = [100, 11, 21, 31, 100, 0, 10, 20, 10, 20, 30, 3, 1, 2]
        #expect(output(of: body, beside: declarations, mode: mode) == printing(expected))
    }

    @Test(arguments: modes)
    func `a loop goes over a field, an element, a parameter, an array of 'self' and a pointee`(mode: [String]) {
        let body = """
            var world = World(row: [1, 2], grid: [[3, 4], [5, 6]])
            for n in &world.row { print(n) }
            for n in mutable world.row { n += 10 }
            for n in &world.grid[1] { print(n) }
            for n in mutable world.grid[0] { n += 10 }
            change(mutable world.row)
            world.grow()
            world.report()
            unsafe {
                let p = ptr(to: mutable world.row)
                for n in mutable p.pointee { n += 1000 }
                for n in &p.pointee { print(n) }
            }
            for n in consume world.row { print(n - 1000) }
            """
        let declarations = """
            struct World(var row: [2 of Int], var grid: [2 of [2 of Int]]) {
                mutating func grow() {
                    for n in mutable self.row { n += 1 }
                    for n in mutable row { n += 1 }
                }
                func report() {
                    for n in &self.row { print(n) }
                    for r in &grid {
                        for n in &r { print(n) }
                    }
                }
            }
            func change(_ row: mutable &[2 of Int]) {
                for n in mutable row { n += 100 }
                for n in &row { print(n) }
            }
            """
        let expected = [1, 2, 5, 6, 111, 112, 113, 114, 13, 14, 5, 6, 1113, 1114, 113, 114]
        #expect(output(of: body, beside: declarations, mode: mode) == printing(expected))
    }

    @Test(arguments: modes)
    func `a loop in a consuming method takes an array out of 'self', and leaves the other fields`(mode: [String]) {
        let body = """
            let wave = Wave(enemies: makeEnemies(), score: 7)
            let score = (consume wave).drain()
            print(score)
            """
        let wave = """
            struct Wave(var enemies: [3 of Enemy], let score: Int) {
                consuming func drain() -> Int {
                    for e in consume self.enemies { spend(consume e) }
                    return score
                }
            }
            """
        let result = output(of: body, beside: "\(declarations)\n\(wave)", mode: mode)
        #expect(result == printing([100, 11, 22, 33, 7]))
    }

    @Test(arguments: modes)
    func `a loop over 'mutable' rows holds one over the elements of each, which changes them all`(mode: [String]) {
        let body = """
            var grid: [8 of [8 of Int]] = .init(repeating: .init(repeating: 1))
            var next = 0
            for row in mutable grid {
                for n in mutable row {
                    n += next
                    next += 1
                }
            }
            var sum = 0
            for row in &grid {
                for n in &row { sum += n }
            }
            print(sum)
            print(grid[7][7])
            """
        #expect(output(of: body, mode: mode) == printing([2080, 64]))
    }

    @Test(arguments: modes)
    func `a loop runs once for one element and never for none`(mode: [String]) {
        let body = """
            var one = [7]
            var none: [0 of Int] = []
            for n in &one { print(n) }
            for n in mutable one { n += 1 }
            for n in consume one { print(n) }
            for n in &none { print(n) }
            for n in mutable none { n += 1 }
            for n in consume none { print(n) }
            print(9)
            """
        #expect(output(of: body, mode: mode) == printing([7, 8, 9]))
    }

    @Test(arguments: modes)
    func `a 'where' picks the elements the body runs for, under each mark`(mode: [String]) {
        let body = """
            var enemies = makeEnemies()
            for e in &enemies where e.hp > 10 { print(e.hp) }
            for e in mutable enemies where e.hp < 30 { e.hp = 0 }
            for e in consume enemies where e.hp > 0 { print(e.hp) }
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing([100, 20, 30, 30]))
    }

    @Test(arguments: modes)
    func `'continue' goes to the next element, 'break' leaves the innermost loop, and 'return' the function`(
        mode: [String],
    ) {
        let body = """
            var grid = [[1, 2, 3], [4, 5, 6], [7, 8, 9]]
            for row in &grid {
                for n in &row where n != 5 {
                    if n == 4 { continue }
                    if n == 8 { break }
                    print(n)
                }
            }
            print(firstAbove(6, in: mutable grid))
            print(grid[2][0])
            """
        let declarations = """
            func firstAbove(_ limit: Int, in grid: mutable &[3 of [3 of Int]]) -> Int {
                for row in mutable grid {
                    for n in mutable row {
                        n += 1
                        if n > limit { return n }
                    }
                }
                return 0
            }
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing([1, 2, 3, 6, 7, 7, 7]))
    }

    @Test(arguments: modes)
    func `a jump in a loop that owns its elements goes where it does in any other`(mode: [String]) {
        let body = """
            for row in [[1, 2, 3], [4, 5, 6], [7, 8, 9]] {
                for n in consume row where n != 5 {
                    if n == 4 { continue }
                    if n == 8 { break }
                    print(n)
                }
            }
            print(firstAbove(6, in: [[1, 2, 3], [4, 5, 6], [7, 8, 9]]))
            print(firstAbove(9, in: [[1, 2, 3], [4, 5, 6], [7, 8, 9]]))
            """
        let declarations = """
            func firstAbove(_ limit: Int, in grid: [3 of [3 of Int]]) -> Int {
                for row in consume grid {
                    for n in consume row {
                        if n > limit { return n }
                    }
                }
                return 0
            }
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing([1, 2, 3, 6, 7, 7, 0]))
    }

    @Test(arguments: modes)
    func `'_' names no element, under each mark`(mode: [String]) {
        let body = """
            var a = [1, 2]
            var passes = 0
            for _ in &a { passes += 1 }
            for _ in mutable a { passes += 10 }
            for _ in consume a { passes += 100 }
            for _ in [1, 2, 3] { passes += 1000 }
            print(passes)
            """
        #expect(output(of: body, mode: mode) == printing([3222]))
    }
}
