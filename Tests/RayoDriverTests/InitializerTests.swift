import Testing

struct `A struct's own 'init'` {
    @Test(arguments: [["--debug"], ["--release"]])
    func `is chosen beside the primary initializer by its arguments, and makes the value through it`(mode: [String]) {
        let source = """
            struct Fraction(let num: Int, let den: Int) {
                init(whole n: Int) { self.init(num: n, den: 1) }
                init(half n: Int) {
                    let two = Fraction.two()
                    self.init(num: n, den: two)
                }
                init(_ n: Int) { self.init(whole: n) }
                static func `init`(_ n: Int) -> Int { n * 10 }
                init(_ n: UInt8) { self.init(half: Int(n)) }
                static func two() -> Int { 2 }
            }
            func show(_ f: Fraction) {
                print(f.num)
                print(f.den)
            }
            func main() {
                show(Fraction(num: 1, den: 3))
                show(Fraction(whole: 4))
                show(Fraction(half: 5))
                show(Fraction(6))
                print(Fraction.`init`(6))
                let byte: UInt8 = 7
                show(Fraction(byte))
            }
            """
        let expected = "1\n3\n4\n1\n5\n2\n6\n1\n60\n7\n2\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `shares its labels with others, among which the arguments' types and the literals pick`(mode: [String]) {
        // Each initializer stores a number of its own, but for the primary one, which stores what it is given.
        let source = """
            struct Level(let value: UInt8) {
                init(value: Float) {
                    _ = value
                    self.init(value: UInt8(10))
                }
                init(value: Int) {
                    _ = value
                    self.init(value: UInt8(20))
                }
            }
            func main() {
                let small: UInt8 = 1
                let large: Float = 1
                print(Int(Level(value: small).value))
                print(Int(Level(value: large).value))
                print(Int(Level(value: 1).value))
                print(Int(Level(value: 1.5).value))
                print(Int(Level(value: 300).value))
            }
            """
        let expected = "1\n10\n20\n10\n20\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `changes the value after 'self.init', and returns what it holds then`(mode: [String]) {
        let source = """
            struct Counter(var count: Int, let step: Int) {
                init(from start: Int, isFast: Bool) {
                    if isFast {
                        self.init(count: start, step: 10)
                    } else {
                        self.init(count: start, step: 1)
                        if start == 0 { return print(99) }
                    }
                    print(self.count)
                    self.count += 1
                    advance()
                    self.advance()
                }
                init(replacing old: Int) {
                    self.init(count: old, step: 1)
                    self = Counter(count: self.count * 2, step: 5)
                }
                mutating func advance() { self.count += self.step }
            }
            struct Span(var start: Int, var end: Int) {
                init(around n: Int) {
                    self.init(start: 0, end: 0)
                    start = n - 1
                    end = n + 1
                }
            }
            func main() {
                print(Counter(from: 1, isFast: true).count)
                print(Counter(from: 5, isFast: false).count)
                print(Counter(from: 0, isFast: false).count)
                let replaced = Counter(replacing: 4)
                print(replaced.count + replaced.step)
                let span = Span(around: 5)
                print(span.start * 10 + span.end)
            }
            """
        let expected = "1\n22\n5\n8\n99\n0\n13\n46\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `moves what it owns into the value, which its caller destroys once`(mode: [String]) {
        let source = """
            struct Torch(let id: Int) { deinit { print(id) } }
            struct Lamp(var torch: Torch, let name: Int) {
                init(_ torch: Torch) { self.init(torch: consume torch, name: 7) }
                init(swapping torch: Torch) {
                    self.init(torch: consume torch, name: 8)
                    self.torch = Torch(id: 3)
                    print(self.name + self.torch.id)
                    self = Lamp(Torch(id: 4))
                    print(40)
                }
                deinit { print(name) }
            }
            func main() {
                let lamp = Lamp(Torch(id: 1))
                print(lamp.torch.id * 100)
                _ = consume lamp
                _ = Lamp(swapping: Torch(id: 2))
            }
            """
        let expected = "100\n7\n1\n2\n11\n8\n3\n40\n7\n4\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }
}

struct `An enum's 'init'` {
    @Test(arguments: [["--debug"], ["--release"]])
    func `makes the value by assigning 'self', which its caller destroys once`(mode: [String]) {
        let source = """
            struct Torch(let id: Int) { deinit { print(id) } }
            enum Slot {
                case empty
                case full(Torch)
                init(count: Int) {
                    if count == 0 {
                        self = .empty
                        return
                    }
                    self = .full(Torch(id: count))
                    douse(count)
                }
                init(_ torch: Torch) { self = Slot.full(consume torch) }
                func worth() -> Int {
                    when &self {
                        .empty { 0 }
                        .full(torch) { torch.id * 10 }
                    }
                }
                mutating func douse(_ count: Int) {
                    if count == 3 { self = .empty }
                }
            }
            func main() {
                for i in 0..<4 {
                    let slot = Slot(count: i)
                    print(slot.worth())
                }
                let slot = Slot(Torch(id: 9))
                print(slot.worth())
            }
            """
        let expected = "0\n10\n1\n20\n2\n3\n0\n90\n9\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }
}
