import LLVM
@testable import RayoLLVM
import Testing

/// The bytes of an array of a hundred thousand Ints, large enough that how many of them a frame holds is plain from
/// the stack a run uses.
private let largeArrayBytes = 800_000

/// The stack a run may use beside the large arrays it holds: the frames of the code that calls the program, and the
/// small values of its own.
private let smallFrameBytes = 64 * 1024

struct StackSlotTests {
    @Test func `the results of calls that replace one array share one slot, in a release build`() throws {
        // `a` and one result live at once, never more.
        let (run, stackBytes) = try runMeasuringStack(replacingOneArray, in: .release)
        #expect(run == InProcessJIT.Run(printed: "8\n", panic: nil))
        #expect(stackBytes <= 2 * largeArrayBytes + smallFrameBytes)
    }

    @Test func `the copies that calls take as owned arguments share one slot, in a release build`() throws {
        // `a` and one copy live at once, never more.
        let (run, stackBytes) = try runMeasuringStack(passingOwnedCopies, in: .release)
        #expect(run == InProcessJIT.Run(printed: "100001\n100001\n1\n", panic: nil))
        #expect(stackBytes <= 2 * largeArrayBytes + smallFrameBytes)
    }

    @Test func `two call results held one after the other share one slot, in a release build`() throws {
        // One array lives at a time, never two.
        let (run, stackBytes) = try runMeasuringStack(summingTwoResults, in: .release)
        #expect(run == InProcessJIT.Run(printed: "100001\n100001\n", panic: nil))
        #expect(stackBytes <= largeArrayBytes + smallFrameBytes)
    }

    @Test func `arrays that calls lend to C share one slot once each call returns, in a release build`() throws {
        // C may keep an array's address only until the call that holds the array returns, so one lives at a time.
        let (run, stackBytes) = try runMeasuringStack(lendingArraysToC, in: .release)
        #expect(run == InProcessJIT.Run(printed: "100001\n100002\n100003\n", panic: nil))
        #expect(stackBytes <= largeArrayBytes + smallFrameBytes)
    }

    @Test(arguments: ["", " -> Int", " -> Pair", " -> [3 of Int]"])
    func `a slot whose address a call may keep ends its life once, just before the one return that every path takes`(
        result: String,
    ) throws {
        // Return early from one path and at the end from the other, each with a part of `held` or nothing.
        let parts = [
            " -> Int": "held[0][1]",
            " -> Pair": "Pair(a: held[0][1], b: held[1][0])",
            " -> [3 of Int]": "copy held[0]",
        ]
        let part = parts[result] ?? ""
        let source = """
            extern(c) func keep(_ p: *Int)
            func f(_ leaves: Bool)\(result) {
                var held: [2 of [3 of Int]] = [[1, 2, 3], [4, 5, 6]]
                unsafe keep(ptr(to: mutable held[1][2]))
                if leaves { return \(part) }
                unsafe keep(ptr(to: mutable held[0][2]))
                return \(part)
            }
            func main() {
                \(result.isEmpty ? "f(true)" : "_ = f(true)")
            }
            """ + programStructs
        try withEmitted(executable(source), in: .release) { module in
            let f = try function(named: "main.f(_: Bool)", in: module)
            let held = try #require(slots(markedBy: "llvm.lifetime.start", in: f).first)

            // Nothing but the return itself follows the end of the slot's life.
            let lines = f.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let ends = lines.indices.filter { lines[$0].contains("llvm.lifetime.end.p0(ptr \(held))") }
            let returns = lines.indices.filter { lines[$0].hasPrefix("ret ") }
            #expect(ends.count == 1)
            #expect(returns == ends.map { $0 + 1 })
        }
    }

    @Test(arguments: Build.allCases)
    func `each return of a function that lends C a slot gives its own result`(build: Build) throws {
        let source = """
            extern(c) func rayo_test_look(_ p: *Int)
            func pick(_ n: Int) -> Pair {
                var held = Pair(a: n, b: 10)
                unsafe rayo_test_look(ptr(to: mutable held.a))
                if n == 1 { return Pair(a: 7, b: held.a) }
                if n == 2 { return consume held }
                return Pair(a: held.b, b: n + 1)
            }
            func main() {
                for n in 1..<4 {
                    let picked = pick(n)
                    print(picked.a)
                    print(picked.b)
                }
            }
            """ + programStructs
        #expect(try run(source, in: build) == InProcessJIT.Run(printed: "7\n1\n2\n10\n10\n4\n", panic: nil))
    }

    @Test func `a function that never returns may lend C a slot`() throws {
        let source = """
            extern(c) func keep(_ p: *Int)
            func spin() {
                var held = 1
                while true { unsafe keep(ptr(to: mutable held)) }
            }
            func main() {
                spin()
            }
            """
        try withEmitted(executable(source), in: .release) { module in
            let spin = try function(named: "main.spin()", in: module)
            #expect(!spin.text.contains("ret "))
        }
    }

    @Test func `every slot but a parameter's lives only while what it holds is in use, in a release build`() throws {
        try withEmitted(executable(slotsOfEveryKind), in: .release) { module in
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            let allocated = instructions(.allocate, in: main).map { String($0.anyValue.text.split(separator: " ")[0]) }
            #expect(Set(slots(markedBy: "llvm.lifetime.start", in: main)) == Set(allocated))
            #expect(Set(slots(markedBy: "llvm.lifetime.end", in: main)) == Set(allocated))
            #expect(allocated.count == 7)
        }
    }

    @Test func `an array is filled in place, straight from a value that lies apart from it`() throws {
        // `a` and `i` have a slot each, and so does the count of each of the two loops that fill `a`.
        let source = """
            func main() {
                var a: [2 of Int] = .init(repeating: 0)
                print(a[0])
                let i = 3
                a = .init(repeating: i)
                print(a[1])
            }
            """
        try withEmitted(executable(source), in: .release) { module in
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: main).count == 4)
        }
    }

    @Test func `a debug build marks no slot's life`() throws {
        // Code generation that doesn't optimise discards the marks, so they would only cost the compile time.
        try withEmitted(executable(slotsOfEveryKind), in: .debug) { module in
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: main).count == 7)
            #expect(slots(markedBy: "llvm.lifetime.start", in: main).isEmpty)
            #expect(slots(markedBy: "llvm.lifetime.end", in: main).isEmpty)
        }
    }

    /// The names of the slots that calls of the lifetime marker `marker` in `function` take, in the order the calls
    /// come.
    private func slots(markedBy marker: String, in function: Function) -> [String] {
        // Each call is a line of its own, which ends in the slot's name and the call's closing parenthesis.
        let call = "call void @\(marker).p0(ptr "
        let calls = function.text.split(separator: "\n").filter { $0.contains(call) }
        return calls.map { line in String(line.split(separator: call)[1].dropLast()) }
    }
}

/// A program whose `main` holds slots of every kind but a parameter's. `p` and `a` lie in slots of their own, from
/// their declarations to their retirements. A struct and an array built from parts of the places they replace are each
/// built in a slot of their own, then copied in. Each loop that fills an array counts in a slot of its own, and the
/// element that fills the array it lies in is kept in another.
private let slotsOfEveryKind = """
    func main() {
        var p = Pair(a: 1, b: 2)
        p = Pair(a: p.b, b: p.a)
        print(p.a)
        var a: [2 of Int] = .init(repeating: 0)
        a = [a[1], a[0]]
        a = .init(repeating: a[1])
        print(a[0])
    }
    """ + programStructs

/// A program that replaces `a` four times a pass with what `refilled` returns. `refilled` reads `a`, so each result
/// goes to a slot of its own before it is copied into `a`. It holds no array itself, so the stack is the same whether
/// or not optimising inlines it. The loop goes on while `a[1]` is under 8, which only running the passes works out, so
/// optimising leaves them in the code. It prints 8.
private let replacingOneArray = """
    func refilled(_ a: &[100000 of Int], _ i: UInt) -> [100000 of Int] {
        .init(repeating: a[i] + 1)
    }
    func main() {
        var a: [100000 of Int] = .init(repeating: 0)
        var i: UInt = 0
        while a[1] < 8 {
            a = refilled(&a, i)
            a = refilled(&a, i + 1)
            a = refilled(&a, i + 2)
            a = refilled(&a, i + 3)
            i += 1
        }
        print(a[2])
    }
    """

/// A program that passes a copy of its array `a` to `bumpedSum` twice, which bumps one element of its copy and sums
/// them all, then reads `a` again. Each sum reads the whole copy, so optimising keeps each copy in memory. It prints
/// 100001 twice, then 1.
private let passingOwnedCopies = """
    func bumpedSum(_ a: [100000 of Int], _ i: UInt) -> Int {
        a[i] += 1
        var sum = 0
        var j: UInt = 0
        while j < 100000 {
            sum += a[j]
            j += 1
        }
        return sum
    }
    func main() {
        let a: [100000 of Int] = .init(repeating: 1)
        print(bumpedSum(copy a, 3))
        print(bumpedSum(copy a, 5))
        print(a[3])
    }
    """

/// A program that calls `lend` three times, which has C look at an array of its own, then sums the array. Each sum
/// reads the whole array, so optimising keeps each array in memory. It prints 100001, 100002 and 100003.
private let lendingArraysToC = """
    extern(c) func rayo_test_look(_ p: *Int)
    func lend(_ x: Int) -> Int {
        var a: [100000 of Int] = .init(repeating: 1)
        a[3] += x
        unsafe rayo_test_look(ptr(to: mutable a[0]))
        var total = 0
        var j: UInt = 0
        while j < 100000 {
            total += a[j]
            j += 1
        }
        return total
    }
    func main() {
        print(lend(1))
        print(lend(2))
        print(lend(3))
    }
    """

/// A program whose `main` holds the array a call of `filled` makes, bumps one of its elements and lends it to `sum`,
/// then does the same with a second call's array, printing each sum. Each array retires once `sum` has read it, and
/// each sum reads the whole array, so optimising keeps each array in memory. It prints 100001 twice.
private let summingTwoResults = """
    func filled() -> [100000 of Int] {
        .init(repeating: 1)
    }
    func sum(_ a: &[100000 of Int]) -> Int {
        var total = 0
        var j: UInt = 0
        while j < 100000 {
            total += a[j]
            j += 1
        }
        return total
    }
    func main() {
        var three = filled()
        three[3] += 1
        print(sum(&three))
        var five = filled()
        five[5] += 1
        print(sum(&five))
    }
    """
