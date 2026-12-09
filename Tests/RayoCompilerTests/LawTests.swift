import Foundation
import Testing
import RayoCompiler

/// The z3 on the search path, which the verifier asks whether a law can fail.
private let z3: URL? = {
    let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let candidates = path.split(separator: ":").map { URL(fileURLWithPath: String($0)).appendingPathComponent("z3") }
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
}()

/// Runs z3 on each of `scripts`, SMT-LIB scripts, giving it `secondsPerCheck` for each `check-sat`, or as long as
/// each needs where that's nil, and gives what it prints for each, or nil where it can't run.
private func solve(_ scripts: [String], secondsPerCheck: Int?) -> [String?] {
    scripts.map { solve($0, secondsPerCheck: secondsPerCheck) }
}

/// Runs z3 on `script`, an SMT-LIB script, giving it `secondsPerCheck` for each `check-sat`, or as long as each needs
/// where that's nil, and gives what it prints, or nil where it can't run.
private func solve(_ script: String, secondsPerCheck: Int?) -> String? {
    guard let z3 else { return nil }
    let process = Process()
    process.executableURL = z3
    process.arguments = ["-in"] + (secondsPerCheck.map { ["-t:\($0 * 1000)"] } ?? [])
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    guard (try? process.run()) != nil else { return nil }
    input.fileHandleForWriting.write(Data(script.utf8))
    try? input.fileHandleForWriting.close()
    let printed = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: printed, as: UTF8.self)
}

/// What `rayoc --verify` gives for `source`, saved as `main.rayo`.
private func verify(_ source: String, _ options: [String] = []) -> CompilerResult {
    Compiler.run(["--verify"] + options + ["main.rayo"], readFile: { $0 == "main.rayo" ? Array(source.utf8) : nil },
                 writeFile: { _, _ in false }, solve: solve)
}

/// The value a counterexample line gives `name`, such as `x` in `…, when x = 5, y = 2`.
private func value(of name: String, in line: Substring) throws -> Int128 {
    let assignments = try #require(line.split(separator: ", when ").last).split(separator: ", ")
    let assignment = try #require(assignments.first { $0.hasPrefix("\(name) = ") })
    return try #require(Int128(assignment.dropFirst(name.count + 3)))
}

@Suite(.enabled(if: z3 != nil, "z3 is on the search path"))
struct LawTests {
    @Test func `a file's laws go to the solver together, so that it may solve them at once`() {
        let source = """
            law func addingZeroKeepsAValue(x: Int) {
                assert(x + 0 == x)
            }

            law func doublingGrows(x: Int) {
                assert(x * 2 >= x)
            }

            law func negatingTwiceKeepsAValue(x: Int) {
                assume(x > 0)
                assert(-(-x) == x)
            }
            """
        var batches: [[Int?]] = []
        let result = Compiler.run(
            ["--verify", "--timeout=3", "main.rayo"], readFile: { $0 == "main.rayo" ? Array(source.utf8) : nil },
            writeFile: { _, _ in false },
            solve: { scripts, secondsPerCheck in
                batches.append(scripts.map { _ in secondsPerCheck })
                return solve(scripts, secondsPerCheck: secondsPerCheck)
            },
        )
        #expect(result.standardOutput.hasPrefix("""
            law addingZeroKeepsAValue(x: Int): proved
            law doublingGrows(x: Int): failed

            """))
        #expect(result.standardOutput.hasSuffix("law negatingTwiceKeepsAValue(x: Int): proved\n"))
        // The laws are asked at once whether they can fail, then those that can are asked at once for inputs that do.
        #expect(batches == [[3, 3, 3], [3]])
    }

    @Test func `a law that holds for every input is proved`() {
        let result = verify("""
            law func addingZeroKeepsAValue(x: Int) {
                assert(x + 0 == x)
            }
            """)
        #expect(result.errors == "")
        #expect(result.standardOutput == "law addingZeroKeepsAValue(x: Int): proved\n")
        #expect(result.exitCode == 0)
    }

    @Test func `a failed assertion is reported with inputs that fail it`() throws {
        let result = verify("""
            law func doublingGrows(x: Int) {
                assert(x * 2 >= x)
            }
            """)
        let lines = result.standardOutput.split(separator: "\n")
        #expect(lines.first == "law doublingGrows(x: Int): failed")
        let overflow = try #require(lines.first { $0.hasPrefix("  main.rayo:2:12: integer overflow, when ") })
        let overflowing = try value(of: "x", in: overflow)
        #expect(overflowing > Int128(Int.max) / 2 || overflowing < Int128(Int.min) / 2)
        let assertion = try #require(lines.first { $0.hasPrefix("  main.rayo:2:5: assertion failed, when ") })
        #expect(try value(of: "x", in: assertion) < 0)
        #expect(result.exitCode == 1)
    }

    @Test func `a law follows calls into the functions it reaches`() throws {
        let result = verify("""
            law func absoluteIsNeverNegative(x: Int) {
                assert(absolute(x) >= 0)
            }

            func absolute(_ x: Int) -> Int {
                if x < 0 { return -x }
                return x
            }
            """)
        let lines = result.standardOutput.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines.first == "law absoluteIsNeverNegative(x: Int): failed")
        #expect(lines.last == "  main.rayo:6:23: integer overflow, when x = -9223372036854775808")
    }

    @Test func `an assumption narrows the inputs a law holds for`() {
        let result = verify("""
            law func clampStaysBetweenItsBounds(x: Int, low: Int, high: Int) {
                assume(low <= high)
                let clamped = clamp(x, low, high)
                assert(low <= clamped && clamped <= high)
            }

            func clamp(_ x: Int, _ low: Int, _ high: Int) -> Int {
                if x < low { return low }
                if x > high { return high }
                return x
            }
            """)
        #expect(result.standardOutput == "law clampStaysBetweenItsBounds(x: Int, low: Int, high: Int): proved\n")
        #expect(result.exitCode == 0)
    }

    @Test func `a mutable argument holds what the call leaves in it`() throws {
        let result = verify("""
            struct Account(var balance: Int)

            func deposit(_ account: mutable &Account, _ amount: Int) {
                account.balance += amount
            }

            law func depositingAddsTheAmount(start: Int, amount: Int) {
                assume(start >= 0 && amount >= 0 && start <= 1000000 && amount <= 1000000)
                var account = Account(balance: start)
                deposit(mutable account, amount)
                assert(account.balance == start + amount)
            }

            law func depositingAnyAmount(start: Int, amount: Int) {
                var account = Account(balance: start)
                deposit(mutable account, amount)
            }
            """)
        let lines = result.standardOutput.split(separator: "\n")
        #expect(lines.first == "law depositingAddsTheAmount(start: Int, amount: Int): proved")
        #expect(lines.dropFirst().first == "law depositingAnyAmount(start: Int, amount: Int): failed")
        let overflow = try #require(lines.last)
        #expect(overflow.hasPrefix("  main.rayo:4:5: integer overflow, when start = "))
        let sum = try value(of: "start", in: overflow) + value(of: "amount", in: overflow)
        #expect(sum > Int128(Int.max) || sum < Int128(Int.min))
    }

    @Test func `an index past an array's end is reported`() throws {
        let result = verify("""
            law func everyElementIsReachable(a: [4 of Int], i: UInt) {
                _ = a[i]
            }
            """)
        let lines = result.standardOutput.split(separator: "\n")
        #expect(lines.first == "law everyElementIsReachable(a: [4 of Int], i: UInt): failed")
        let pastEnd = try #require(lines.last)
        #expect(pastEnd.hasPrefix("  main.rayo:2:11: index out of range, when a[0] = "))
        #expect(try value(of: "i", in: pastEnd) >= 4)
    }

    @Test func `a loop is followed up to the bound, and a run past it leaves the law unproved`() throws {
        let source = """
            law func countingDownReachesZero(n: UInt) {
                assume(n <= 10)
                var left = n
                while left > 0 {
                    left -= 1
                }
                assert(left == 0)
            }
            """
        #expect(verify(source).standardOutput == "law countingDownReachesZero(n: UInt): proved\n")

        let unproved = verify(source, ["--unwind=4"])
        let lines = unproved.standardOutput.split(separator: "\n")
        #expect(lines.first == "law countingDownReachesZero(n: UInt): not proved")
        let pastBound = try #require(lines.last)
        #expect(pastBound.hasPrefix(
            "  main.rayo:4:11: a loop may run more than 4 times; raise --unwind to follow it further, when n = "))
        #expect((5...10).contains(try value(of: "n", in: pastBound)))
        #expect(unproved.exitCode == 1)
    }

    @Test func `a recursive call is followed up to the bound`() {
        let source = """
            func factorial(_ n: UInt) -> UInt {
                if n == 0 { return 1 }
                return n * factorial(n - 1)
            }

            law func factorialIsPositive(n: UInt) {
                assume(n <= 5)
                assert(factorial(n) > 0)
            }
            """
        #expect(verify(source).standardOutput == "law factorialIsPositive(n: UInt): proved\n")
        #expect(verify(source, ["--unwind=3"]).standardOutput.hasPrefix("""
            law factorialIsPositive(n: UInt): not proved
              main.rayo:3:16: calls may nest more than 3 deep
            """))
    }

    @Test func `a sort's nested loops are followed on every input`() {
        let result = verify("""
            func sort(_ a: mutable &[5 of Int]) {
                var i: UInt = 1
                while i < a.count {
                    var j = i
                    while j > 0 && a[j - 1] > a[j] {
                        let earlier = a[j - 1]
                        a[j - 1] = a[j]
                        a[j] = earlier
                        j -= 1
                    }
                    i += 1
                }
            }

            law func sortingOrdersTheElements(a: [5 of Int]) {
                var sorted = copy a
                sort(mutable sorted)
                var k: UInt = 1
                while k < sorted.count {
                    assert(sorted[k - 1] <= sorted[k])
                    k += 1
                }
            }
            """)
        #expect(result.standardOutput == "law sortingOrdersTheElements(a: [5 of Int]): proved\n")
    }

    @Test func `a check the solver can't decide in its time leaves the law unproved`() {
        // Whether the product of two odd numbers can be a given odd number is a factoring problem, which a solver
        // that reasons on bits takes far longer than a second over.
        let result = verify("""
            law func noFactors(x: UInt, y: UInt) {
                assume(x > 1 && y > 1 && x < 4294967296 && y < 4294967296)
                assert(x * y != 18446744030759878681)
            }
            """, ["--timeout=1"])
        #expect(result.standardOutput == """
            law noFactors(x: UInt, y: UInt): not proved
              main.rayo:3:5: assertion failed, which the solver couldn't decide

            """)
        #expect(result.exitCode == 1)
    }

    @Test func `a law that reaches a pointer can't be verified`() {
        let result = verify("""
            law func printing(x: Int) {
                print(x)
            }
            """)
        #expect(result.standardOutput.hasPrefix("law printing(x: Int): can't be verified\n"))
        #expect(result.standardOutput.hasSuffix(": it uses a pointer\n"))
        #expect(result.exitCode == 1)
    }

    @Test func `a law with errors reports them, and verifies nothing`() {
        let result = verify("""
            law func broken(x: Int) {
                assert(x)
            }
            """)
        #expect(result.standardOutput == "")
        #expect(result.errors.hasPrefix("main.rayo:2:12: error"))
        #expect(result.exitCode == 1)
    }

    @Test func `a timeout of 'none' lets the solver take as long as each check needs`() {
        let source = """
            law func addingZeroKeepsAValue(x: Int) {
                assert(x + 0 == x)
            }
            """
        var limits: [Int?] = []
        let result = Compiler.run(
            ["--verify", "--timeout=none", "main.rayo"], readFile: { $0 == "main.rayo" ? Array(source.utf8) : nil },
            writeFile: { _, _ in false },
            solve: { scripts, secondsPerCheck in
                limits.append(secondsPerCheck)
                return solve(scripts, secondsPerCheck: secondsPerCheck)
            },
        )
        #expect(result.standardOutput == "law addingZeroKeepsAValue(x: Int): proved\n")
        #expect(limits == [nil])
    }

    @Test func `a bound is taken only with '--verify'`() {
        let result = Compiler.run(["--check", "--unwind=3", "main.rayo"], readFile: { _ in [] }) { _, _ in false }
        #expect(result.exitCode == 2)
    }

    @Test(arguments: [
        ["--timeout=0"], ["--timeout=never"], ["--timeout="], ["--timeout=none", "--timeout=5"],
        ["--timeout=5", "--timeout=none"], ["--unwind=none"],
    ])
    func `a limit is a positive count, or 'none' for the timeout, given once`(options: [String]) {
        let arguments = ["--verify"] + options + ["main.rayo"]
        let result = Compiler.run(arguments, readFile: { _ in [] }) { _, _ in false }
        #expect(result.exitCode == 2)
    }

    @Test func `a build leaves laws out of the program`() {
        let source = """
            func main() {}

            law func unreached(x: Int) {
                assert(x == x)
            }
            """
        let result = Compiler.run(["--emit=ir", "main.rayo"], readFile: { _ in Array(source.utf8) }) { _, _ in false }
        #expect(result.exitCode == 0)
        #expect(!result.standardOutput.contains("unreached"))
    }
}
