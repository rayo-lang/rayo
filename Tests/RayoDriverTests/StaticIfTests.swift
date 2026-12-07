import Testing
import RayoDriver

/// What a program that prints 1 on macOS, 2 on Linux and 3 on Windows prints on the host.
private let hostNumber: String = {
    #if os(macOS)
    "1"
    #elseif os(Linux)
    "2"
    #else
    "3"
    #endif
}()

struct StaticIfTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `at the top level, a function declared in each branch under one name runs the host's`(mode: [String]) {
        let source = """
            static if target.platform == .macOS {
                func number() -> Int { 1 }
            } else static if target.platform == .linux {
                func number() -> Int { 2 }
            } else {
                func number() -> Int { 3 }
            }
            func main() {
                print(number())
            }
            """
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "\(hostNumber)\n", errors: ""))
    }

    @Test(arguments: [["--debug"], ["--release"]])
    func `in a function's body, the statements of the host's branch run where it stands`(mode: [String]) {
        let source = """
            func main() {
                var total = 10
                static if target.platform == .windows {
                    let n = 3
                    total += n
                } else static if target.platform != .linux && !(target.platform == .windows) {
                    let n = 1
                    total += n
                } else {
                    let n = 2
                    total += n
                }
                static if target.platform == .linux || (target.platform == .windows) {
                    total += 1
                }
                print(total)
            }
            """
        let expected = switch hostNumber {
        case "1": "11"
        case "2": "13"
        default: "14"
        }
        #expect(run(source, options: mode) == CommandResult(exitCode: 0, output: "\(expected)\n", errors: ""))
    }
}
