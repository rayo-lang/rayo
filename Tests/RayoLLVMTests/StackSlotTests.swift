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
        #expect(run == InProcessJIT.Run(printed: "2\n", panic: nil))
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

    @Test func `every slot but a parameter's lives only while what it holds is in use, in a release build`() throws {
        try withEmitted(executable(slotsOfEveryKind), in: .release) { module in
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            let allocated = instructions(.allocate, in: main).map { String($0.anyValue.text.split(separator: " ")[0]) }
            #expect(Set(slots(markedBy: "llvm.lifetime.start", in: main)) == Set(allocated))
            #expect(Set(slots(markedBy: "llvm.lifetime.end", in: main)) == Set(allocated))
            #expect(allocated.count == 5)
        }
    }

    @Test func `a debug build marks no slot's life`() throws {
        // Code generation that doesn't optimise discards the marks, so they would only cost the compile time.
        try withEmitted(executable(slotsOfEveryKind), in: .debug) { module in
            let main = try function(named: RuntimeFunction.main.symbol, in: module)
            #expect(instructions(.allocate, in: main).count == 5)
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
/// built in a slot of their own, then copied in, and the loop that fills an array counts in a slot of its own.
private let slotsOfEveryKind = """
    func main() {
        var p = Pair(a: 1, b: 2)
        p = Pair(a: p.b, b: p.a)
        print(p.a)
        var a: [2 of Int] = .init(repeating: 0)
        a = [a[1], a[0]]
        print(a[0])
    }
    """ + programStructs

/// A program that replaces `a` four times a pass with what `bump` returns. `bump` reads `a`, so each result goes to a
/// slot of its own before it is copied into `a`. The loop goes on while `a[1]` is under 2, which only running the
/// passes works out, so optimising leaves them in the code. It prints 2.
private let replacingOneArray = """
    func bump(_ a: &[100000 of Int], _ i: UInt) -> [100000 of Int] {
        var b = copy a
        b[i] += 1
        return consume b
    }
    func main() {
        var a: [100000 of Int] = .init(repeating: 0)
        var i: UInt = 0
        while a[1] < 2 {
            a = bump(&a, i)
            a = bump(&a, i + 1)
            a = bump(&a, i + 2)
            a = bump(&a, i + 3)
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
