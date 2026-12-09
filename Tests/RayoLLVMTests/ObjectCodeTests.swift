import Foundation
import Testing
import LLVM
import RayoIR
import RayoLLVM

struct ObjectCodeTests {
    @Test(arguments: Build.allCases)
    func `a program compiles to an object file for the host, in debug and in release`(build: Build) throws {
        let objectCode = try compile(executable("func main() { print(42) }"), for: build)
        let headers = try llvmTool("llvm-readobj", ["--file-headers"], on: objectCode)
        #expect(headers.contains("Format: \(hostFormat)"))
        #expect(headers.contains("Arch: \(hostArchitecture)\n"))
    }

    @Test(arguments: Build.allCases)
    func `a move of a local compiles to the code that a read of it does, in debug and in release`(
        build: Build,
    ) throws {
        /// A program that stores 42 in one local, then takes it into another as `taking` writes it, and prints that
        /// one.
        func handingOn(_ taking: String) throws -> IRExecutable {
            try executable("""
                func main() {
                    let x = 42
                    let y = \(taking)
                    print(y)
                }
                """)
        }

        #expect(try compile(handingOn("consume x"), for: build) == compile(handingOn("x"), for: build))
    }

    @Test(.timeLimit(.minutes(1)), arguments: Build.allCases)
    func `a program that fills, passes and returns arrays of a hundred thousand elements compiles quickly`(
        build: Build,
    ) throws {
        // `main` fills an array of Ints, an array of arrays of Trios and an array of arrays of Pairs, and hands each
        // through a function that returns a copy of what it borrows.
        let source = """
            func main() {
                var ints: [100000 of Int] = .init(repeating: 0)
                ints = relay(&ints)
                print(ints[99999])
                let trio = Trio(a: 2, b: 3, c: true)
                let row: [100 of Trio] = .init(repeating: consume trio)
                var trios: [1000 of [100 of Trio]] = .init(repeating: consume row)
                trios = relay(&trios)
                print(trios[999][99].a)
                let pair = Pair(a: 4, b: 5)
                let couple: [2 of Pair] = .init(repeating: consume pair)
                var pairs: [100000 of [2 of Pair]] = .init(repeating: consume couple)
                pairs = relay(&pairs)
                print(pairs[99999][1].b)
            }
            func relay(_ a: &[100000 of Int]) -> [100000 of Int] {
                copy a
            }
            func relay(_ a: &[1000 of [100 of Trio]]) -> [1000 of [100 of Trio]] {
                copy a
            }
            func relay(_ a: &[100000 of [2 of Pair]]) -> [100000 of [2 of Pair]] {
                copy a
            }
            """
        let objectCode = try compile(executable(source + programStructs), for: build)
        #expect(!objectCode.isEmpty)
    }

    @Test func `a debug build checks integer arithmetic for overflow, and a release build emits no check`() throws {
        let overflows = try executable("""
            func main() {
                let x = 9223372036854775807
                print(x + 1)
            }
            """)
        let report = Array("panic: integer overflow".utf8)
        #expect(try compile(overflows, for: .debug).firstRange(of: report) != nil)
        #expect(try compile(overflows, for: .release).firstRange(of: report) == nil)
    }
}
