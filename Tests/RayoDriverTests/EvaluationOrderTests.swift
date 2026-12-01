import Testing
import RayoDriver

struct EvaluationOrderTests {
    // Each operand that reads `x` comes before one that changes it, which must not change the value already read.
    // Each case prints what it read, then `x` as the later operand left it.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an operand's value is read before a later operand changes its place`(mode: [String]) {
        let source = """
            func main() {
                let c = true
                var x = 1
                print(x + unsafe {
                    x = 5
                    1
                })
                print(x)
                x = 1
                print(x + if c {
                    x = 5
                    1
                } else { 1 })
                print(x)
                x = 1
                print(x + bump(mutable x))
                print(x)
                x = 1
                print(add(x, unsafe {
                    x = 5
                    1
                }))
                print(x)
                x = 1
                let pair = [x, bump(mutable x)]
                print(pair[0])
                print(x)
                x = 1
                x += unsafe {
                    x = 5
                    x
                }
                print(x)
            }
            func bump(_ x: mutable &Int) -> Int {
                x += 1
                return 0
            }
            func add(_ a: Int, _ b: Int) -> Int { a + b }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "2\n5\n2\n5\n1\n2\n2\n5\n1\n2\n6\n", errors: "",
        ))
    }

    // A call may change a place through a pointer it is given, inside a value or on its own, so each operand that
    // reads `x` comes before it. Each case prints what it read, then `x` as the call left it.
    @Test(arguments: [["--debug"], ["--release"]])
    func `an operand's value is read before a later call changes its place through a pointer`(mode: [String]) {
        let source = """
            struct Holder(var p: *Int)
            func set(_ p: *Int) -> Int {
                unsafe {
                    p.pointee = 5
                }
                return 1
            }
            func setHeld(_ h: &Holder) -> Int {
                set(h.p)
            }
            func setAll(_ a: [1 of Holder]) -> Int {
                setHeld(a[0])
            }
            func main() {
                var x = 1
                let p = unsafe ptr(to: mutable x)
                print(x + set(p))
                print(x)
                x = 1
                print(unsafe p.pointee + set(p))
                print(x)
                x = 1
                let h = Holder(p: p)
                print(x + setHeld(h))
                print(x)
                x = 1
                print(x + setAll([Holder(p: p)]))
                print(x)
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "2\n5\n2\n5\n2\n5\n2\n5\n", errors: "",
        ))
    }
}
