/// A program of branches, loops, moves and assignments, drawn from a seed. A log counts how often each value it makes
/// was destroyed, and the program ends by printing the number of each value that wasn't destroyed once, and then how
/// many it made. A dark lamp has no number, so nothing counts it. No program makes a broken one, and destroying one
/// prints a line of its own.
///
/// The checker takes every such program: a value is used only where every path holds it, and each one stored is read.
struct GeneratedProgram {
    /// What every path to a point left in a local.
    private struct Holding: Equatable {
        let isPair: Bool
        /// Whether no path moved the whole value, so a part that moved out may be given another.
        var isWhole = true
        /// Whether every path holds the part, one for a torch and two for a pair.
        var parts: [Bool]

        /// Whether every path holds all of the value.
        var isFull: Bool { isWhole && parts.allSatisfy(\.self) }

        /// Whether every path holds at least what `other` does.
        func covers(_ other: Holding) -> Bool {
            joined(with: other) == other
        }

        /// What the paths of `self` and `other` both hold.
        func joined(with other: Holding) -> Holding {
            var joined = self
            joined.isWhole = isWhole && other.isWhole
            joined.parts = zip(parts, other.parts).map { $0 && $1 }
            return joined
        }

        static func torch() -> Holding { Holding(isPair: false, parts: [true]) }
        static func pair() -> Holding { Holding(isPair: true, parts: [true, true]) }
    }

    /// The locals in scope by name, or nil where no path reaches.
    private typealias State = [String: Holding]

    /// A loop around the statement being written.
    private struct Loop {
        /// What the locals held where the loop began, which every pass must find again.
        let entry: State
        /// What each `break` leaves in them.
        var exits: [State] = []
    }

    private var random: Random
    private var state: State? = [:]
    private var loops: [Loop] = []
    private var nextName = 0
    private var lines: [String] = []

    /// The text of the program that `seed` gives.
    static func source(seed: UInt64) -> String {
        var program = GeneratedProgram(random: Random(state: seed))
        program.block(depth: 0)
        return """
            struct Log(var made: UInt, var ends: [10000 of Int8])
            struct Torch(let id: UInt, let log: *Log) {
                deinit { unsafe { log.pointee.ends[id] += 1 } }
            }
            struct Pair(var a: Torch, var b: Torch)
            enum Slot { case full(Torch, Torch), one(Torch), empty }
            enum Lamp {
                case lit(UInt, *Log, Torch), dual(UInt, *Log, Torch, Torch), dark, broken
                deinit {
                    if self == .dark { return }
                    when consume self {
                        .lit(id, log, _) { unsafe { log.pointee.ends[id] += 1 } }
                        .dual(id, log, a, _) {
                            take(consume a)
                            unsafe { log.pointee.ends[id] += 1 }
                        }
                        .dark {}
                        .broken { print(0) }
                    }
                }
            }
            func torch(_ n: *Log) -> Torch {
                unsafe {
                    n.pointee.made += 1
                    return Torch(id: n.pointee.made, log: n)
                }
            }
            func pair(_ n: *Log) -> Pair { Pair(a: torch(n), b: torch(n)) }
            func slot(_ n: *Log, _ s: mutable &Int) -> Slot {
                if coin(mutable s) { return .full(torch(n), torch(n)) }
                if coin(mutable s) { return .one(torch(n)) }
                return .empty
            }
            func lamp(_ n: *Log, _ s: mutable &Int) -> Lamp {
                if coin(mutable s) { return .dark }
                let id = unsafe {
                    n.pointee.made += 1
                    n.pointee.made
                }
                return if coin(mutable s) { .lit(id, n, torch(n)) } else { .dual(id, n, torch(n), torch(n)) }
            }
            func coin(_ s: mutable &Int) -> Bool {
                s = (s * 1105 + 12345) % 65536
                return s / 256 % 2 == 0
            }
            func take(_ t: Torch) { consume t }
            func take(_ p: Pair) { consume p }
            func take(_ l: Lamp) { consume l }
            func pass(_ t: Torch) -> Torch { consume t }
            func use(_ n: UInt) { _ = n }
            func f(_ n: *Log, _ s: mutable &Int) {
            \(program.lines.joined(separator: "\n"))
            }
            func main() {
                var log = Log(made: 0, ends: .init(repeating: 0))
                var s = \(seed % 65536)
                let n = unsafe ptr(to: mutable log)
                for _ in 0..<6 { f(n, mutable s) }
                for i in 1...unsafe n.pointee.made {
                    if unsafe n.pointee.ends[i] != 1 { print(i) }
                }
                print(unsafe n.pointee.made)
            }
            """
    }

    private init(random: Random) {
        self.random = random
    }

    /// Writes a block of a few statements, whose locals end with it. No statement follows one that jumps.
    private mutating func block(depth: Int) {
        let outer = state?.keys.map(\.self) ?? []
        for _ in 0..<(depth == 0 ? 9 : 1 + random.below(4)) where state != nil {
            statement(depth: depth)
        }
        state = state?.filter { outer.contains($0.key) }
    }

    /// Writes a statement, one that the locals in scope allow.
    private mutating func statement(depth: Int) {
        let isNested = depth > 0 && depth < 4
        switch random.below(depth < 4 ? 18 : 9) {
        case 0...1:
            declare()
        case 2...4:
            move()
        case 5...6:
            assign()
        case 7:
            choose()
        case 8 where isNested || depth == 4:
            jump()
        case 9...11:
            branch(depth: depth)
        case 12:
            loop("for _ in 0..<3", depth: depth)
        case 13:
            loop("while coin(mutable s)", depth: depth)
        case 14:
            elements(depth: depth)
        case 15:
            match(depth: depth)
        case 16...17:
            lamp(depth: depth)
        default:
            write("use(\(temporary()).id)")
        }
    }

    // MARK: Statements

    /// Declares a local that holds a torch or a pair.
    private mutating func declare() {
        let isPair = random.coin()
        let name = newName(isPair ? "p" : "t")
        write("var \(name) = \(value(isPair: isPair))")
        store(name, isPair ? .pair() : .torch())
    }

    /// Moves a value, or a part of one, that every path holds.
    private mutating func move() {
        guard let (name, part) = heldPlace() else {
            return declare()
        }
        let place = place(name, part)
        let isPair = part == nil && holding(name).isPair
        clear(name, part)
        switch random.below(4) {
        case 0:
            write("consume \(place)")
        case 1:
            write("take(consume \(place))")
        case 2 where !isPair:
            write("use(pass(consume \(place)).id)")
        default:
            let other = newName(isPair ? "p" : "t")
            write("var \(other) = consume \(place)")
            store(other, isPair ? .pair() : .torch())
        }
    }

    /// Gives a local, or a part of one that no path moved whole, another value.
    private mutating func assign() {
        guard let name = names().randomElement(using: &random) else {
            return declare()
        }
        let holding = holding(name)
        if holding.isPair, holding.isWhole, random.coin() {
            let part = random.below(2)
            write("\(place(name, part)) = \(value(isPair: false))")
            state?[name]?.parts[part] = true
            write("use(\(place(name, part)).id)")
        } else if !holding.isPair, holding.isFull, random.coin() {
            write("\(name) = pass(consume \(name))")
            store(name, holding)
        } else {
            write("\(name) = \(value(isPair: holding.isPair))")
            store(name, holding.isPair ? .pair() : .torch())
        }
    }

    /// Has a condition choose which of two torches a call takes.
    private mutating func choose() {
        let torches = heldTorches()
        guard torches.count > 1 else {
            return declare()
        }
        let chosen = torches.shuffled(using: &random)
        write("take(if coin(mutable s) { consume \(place(chosen[0])) } else { consume \(place(chosen[1])) })")
        clear(chosen[0].name, chosen[0].part)
        clear(chosen[1].name, chosen[1].part)
    }

    /// Leaves a loop, its pass or the function.
    private mutating func jump() {
        switch random.below(3) {
        case 0 where !loops.isEmpty:
            write("break")
            loops[loops.count - 1].exits.append(state ?? [:])
        case 1 where !loops.isEmpty:
            refill()
            write("continue")
        default:
            write("return")
        }
        state = nil
    }

    private mutating func branch(depth: Int) {
        let entry = state
        write("if coin(mutable s) {")
        block(depth: depth + 1)
        let then = state
        state = entry
        write("} else {")
        block(depth: depth + 1)
        write("}")
        state = Self.joined(then, state)
    }

    private mutating func loop(_ header: String, depth: Int) {
        pass(header, depth: depth) { _ in }
    }

    /// Loops over torches that the loop owns, some of which its passes take.
    private mutating func elements(depth: Int) {
        let name = newName("e")
        let clause = random.coin() ? " where \(name).id % 2 == 0" : ""
        pass("for \(name) in [torch(n), torch(n), torch(n)]\(clause)", depth: depth) { program in
            program.write("use(\(name).id)")
            if program.random.coin() {
                program.write("if coin(mutable s) { take(consume \(name)) }")
            }
        }
    }

    /// Writes a loop of `header`, whose passes begin with what `start` writes and leave each local as they found it.
    private mutating func pass(_ header: String, depth: Int, start: (inout GeneratedProgram) -> Void) {
        // Write the body, and give back what it moved.
        let entry = state ?? [:]
        loops.append(Loop(entry: entry))
        write("\(header) {")
        start(&self)
        block(depth: depth + 1)
        if state != nil {
            refill()
        }
        write("}")

        // The loop may end before any pass, or by a `break`.
        state = loops.removeLast().exits.reduce(entry) { held, exit in
            held.merging(exit) { $0.joined(with: $1) }.filter { entry[$0.key] != nil }
        }
    }

    /// Matches a value that the match owns, whose parts the arms take or leave.
    private mutating func match(depth: Int) {
        let entry = state
        let (a, b) = (newName("a"), newName("b"))
        write("when slot(n, mutable s) {")
        let isGuarded = random.coin()
        write(".full(\(a), _)\(isGuarded ? " where \(a).id % 2 == 0" : "") {")
        write("use(\(a).id)")
        block(depth: depth + 1)
        var exit = state
        if isGuarded {
            state = entry
            write("}\n.full(_, \(b)) {")
            write("if coin(mutable s) { take(consume \(b)) } else { use(\(b).id) }")
            block(depth: depth + 1)
            exit = Self.joined(exit, state)
        }
        state = entry
        write("}\nelse {")
        block(depth: depth + 1)
        write("}\n}")
        state = Self.joined(exit, state)
    }

    /// Makes a value of an enum that declares a `deinit`, moves it or gives its local another, and compares or matches
    /// what the local holds in the end.
    private mutating func lamp(depth: Int) {
        // Make one, and compare it with a case that none holds.
        var name = newName("l")
        write("var \(name) = lamp(n, mutable s)")
        write("if \(name) \(random.coin() ? "==" : "!=") .broken { use(1) }")

        switch random.below(4) {
        // Take it on some paths, before others that may leave the scope, and give the local another.
        case 0:
            write("if coin(mutable s) { consume \(name) }")
            branch(depth: depth)
            guard state != nil else {
                return
            }
            write("\(name) = lamp(n, mutable s)")

        // Give the local another where every path holds one.
        case 1:
            write("\(name) = lamp(n, mutable s)")

        // Move it to another local.
        case 2:
            let other = newName("l")
            write("var \(other) = consume \(name)")
            name = other

        default:
            break
        }

        // Compare it again, move it into a call, or match it whole.
        switch random.below(3) {
        case 0:
            write("if .broken == \(name) { use(2) }")
        case 1:
            write("take(consume \(name))")
        default:
            matchLamp("consume \(name)", depth: depth)
        }
    }

    /// Matches `subject`, whose `deinit` needs it whole until an arm that names a part of it ends.
    private mutating func matchLamp(_ subject: String, depth: Int) {
        // One arm runs a block, which may leave the scope while a name of the arm keeps the lamp whole.
        let entry = state
        let (t, a, b) = (newName("t"), newName("a"), newName("b"))
        write("when \(subject) {")
        write(".dual(_, _, \(a), \(b)) where \(a).id % 2 == 0 {")
        write("use(\(a).id + \(b).id)")
        block(depth: depth + 1)

        // The others change nothing that the paths hold.
        write("}\n.lit(_, _, \(t)) { use(\(t).id) }")
        write("else { use(3) }\n}")
        state = Self.joined(entry, state)
    }

    // MARK: Values and places

    /// Gives another value to each local that holds less than the loop's next pass must find in it.
    private mutating func refill() {
        let entry = loops[loops.count - 1].entry
        for name in names() where entry[name].map({ !holding(name).covers($0) }) ?? false {
            write("\(name) = \(value(isPair: holding(name).isPair))")
            store(name, holding(name).isPair ? .pair() : .torch())
        }
    }

    /// Notes that `name` holds `holding`, and reads it, so that no value goes unread.
    private mutating func store(_ name: String, _ holding: Holding) {
        state?[name] = holding
        write(holding.isPair ? "use(\(name).a.id)\nuse(\(name).b.id)" : "use(\(name).id)")
    }

    private mutating func clear(_ name: String, _ part: Int?) {
        if let part {
            state?[name]?.parts[part] = false
        } else {
            let holding = holding(name)
            state?[name] = Holding(isPair: holding.isPair, isWhole: false, parts: holding.parts.map { _ in false })
        }
    }

    /// An expression that makes a value.
    private mutating func value(isPair: Bool) -> String {
        if isPair {
            random.coin() ? "pair(n)" : "Pair(a: \(value(isPair: false)), b: torch(n))"
        } else {
            random.below(4) == 0 ? temporary() : "torch(n)"
        }
    }

    /// An expression of a torch that leaves something behind for its statement to destroy, or takes a branch.
    private mutating func temporary() -> String {
        [
            "pair(n).a", "pair(n).b",
            "(if coin(mutable s) { torch(n) } else { pair(n).b })",
            "pass(torch(n))",
        ][random.below(4)]
    }

    private func names() -> [String] {
        (state ?? [:]).keys.sorted()
    }

    private func holding(_ name: String) -> Holding {
        state?[name] ?? .torch()
    }

    /// Every torch that every path holds, as the local that holds it and the part of it that it is.
    private func heldTorches() -> [(name: String, part: Int?)] {
        names().flatMap { name -> [(name: String, part: Int?)] in
            let holding = holding(name)
            guard holding.isPair else {
                return holding.isFull ? [(name, nil)] : []
            }
            return holding.parts.indices.filter { holding.isWhole && holding.parts[$0] }.map { (name, $0) }
        }
    }

    private mutating func heldPlace() -> (name: String, part: Int?)? {
        let pairs = names().filter { holding($0).isPair && holding($0).isFull }.map { (name: $0, part: Int?.none) }
        return (heldTorches() + pairs).randomElement(using: &random)
    }

    private func place(_ place: (name: String, part: Int?)) -> String {
        self.place(place.name, place.part)
    }

    private func place(_ name: String, _ part: Int?) -> String {
        part.map { "\(name).\($0 == 0 ? "a" : "b")" } ?? name
    }

    private mutating func newName(_ prefix: String) -> String {
        nextName += 1
        return "\(prefix)\(nextName)"
    }

    private mutating func write(_ line: String) {
        lines.append(line)
    }

    /// What is held where the paths of two states meet, which is the other's where no path reaches one.
    private static func joined(_ first: State?, _ second: State?) -> State? {
        guard let first, let second else {
            return first ?? second
        }
        return first.merging(second) { $0.joined(with: $1) }
    }
}

/// Numbers that a seed decides, by the SplitMix64 method.
private struct Random: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// A number from 0 up to `limit`, which it leaves out.
    mutating func below(_ limit: Int) -> Int {
        Int(next() % UInt64(limit))
    }

    mutating func coin() -> Bool { below(2) == 0 }
}
