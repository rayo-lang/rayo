import Testing

struct `An 'extension'` {
    @Test(arguments: [["--debug"], ["--release"]])
    func `adds members to a struct and an enum, which those in the body call and are called by`(mode: [String]) {
        let source = """
            extension Hero {
                func power() -> Int { rank() * Self.scale() }
                mutating func hit(_ damage: Int) { hp -= damage }
                consuming func retire() -> Int { hp }
                init(fresh id: Int) { self.init(torch: Torch(id: id), hp: 100) }
            }
            struct Torch(let id: Int) { deinit { print(id) } }
            struct Hero(let torch: Torch, var hp: Int) {
                func rank() -> Int { torch.id + bonus() }
                func report() { print(self.power()) }
            }
            extension Hero {
                static func scale() -> Int { 10 }
                func bonus() -> Int { 1 }
                func rank(above other: Int) -> Int { rank() - other }
            }
            enum Door { case shut, open(Int) }
            extension Door {
                init(width: Int) { if width == 0 { self = .shut } else { self = .open(width) } }
                func gap() -> Int { when &self { .shut { 0 } .open(width) { width } } }
                mutating func close() { self = .shut }
                consuming func removed() -> Int { gap() + 1 }
                static func widest() -> Door { .open(9) }
            }
            func main() {
                var hero = Hero(fresh: 4)
                hero.report()
                hero.hit(30)
                print(hero.rank(above: 2))
                print((consume hero).retire())
                var door = Door(width: 7)
                print(door.gap())
                door.close()
                print(door.gap() + Door(width: 0).gap())
                print(Door.widest().removed())
            }
            """
        let expected = "50\n3\n4\n70\n7\n0\n10\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `adds members to a number type and to Bool, whose own conversions still work`(mode: [String]) {
        let source = """
            extension Int {
                init(_ b: Bool) { self = if b { 1 } else { 0 } }
                init(sum a: Int, _ b: Int) { self = a + b }
                func doubled() -> Int { self * 2 }
                mutating func grow(by n: Int) {
                    self += n
                    self = doubled()
                }
                consuming func ended() -> Int { self - 1 }
                static func cap(_ x: Int) -> Int { if x > 9 { 9 } else { x } }
            }
            extension Float { func half() -> Float { self / 2 } }
            extension Bool {
                func flipped() -> Bool { !self }
                init(_ n: Int) { self = n != 0 }
            }
            struct Box(var n: Int)
            func main() {
                var x = Int(true)
                x.grow(by: 4)
                print(x.doubled())
                print(Int.cap(5) + Int.cap(50))
                print((x + 1).doubled().ended())
                print(Int(sum: 3, 4) + Int(false))
                var box = Box(n: 1)
                box.n.grow(by: 1)
                print(box.n)
                let half: Float = 7
                print(Int(half.half()))
                print(Bool(0).flipped())
                let byte: Int8 = -3
                print(Int(byte).doubled())
                print(Int(-8))
            }
            """
        let expected = "20\n14\n21\n7\n4\n3\ntrue\n-6\n-8\n"
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: expected, errors: ""))
    }
}
