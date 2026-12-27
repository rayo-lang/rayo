import Foundation
import Testing
import LLVM
import RayoOwnership
import RayoLLVM
import RayoSource

struct ObjectCodeTests {
    @Test(arguments: Build.allCases)
    func `a library exports local definitions without a runtime entry point`(build: Build) throws {
        // Both functions have potential callers outside this module.
        let module = try ownedProgram("func score() -> Int { 42 }\nfunc other() {}")
        let paths = SourcePaths([.compiled: "games.rayo"])
        let bytes = try LLVMEmitter.objectCode(for: module, sourcePaths: paths, build: build)

        // Mach-O adds a leading underscore to external symbols.
        let exported = try symbols(["--defined-only", "--extern-only"], in: bytes)
        let names = exported.map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 }
        #expect(names.sorted() == [".Y4mainF5otherE", ".Y4mainF5scoreE"])
    }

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
        func handingOn(_ taking: borrowing String) throws -> OwnershipCheckedModule {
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

    @Test(arguments: Build.allCases)
    func `the code that fills, passes and returns arrays doesn't grow with their number of elements`(
        build: Build,
    ) throws {
        // Code for each element would make the second program's ten times the first's. The larger frame and indices may
        // take a few instructions more.
        let short = try compile(relayingArrays(ofHundreds: 100), for: build)
        let long = try compile(relayingArrays(ofHundreds: 1_000), for: build)
        #expect(long.count < short.count * 2)
    }

    /// A program whose `main` fills an array of Ints, an array of arrays of Trios and an array of arrays of Pairs, and
    /// hands each through a function that returns a copy of what it borrows. Each array has `hundreds` times a hundred
    /// elements in all.
    private func relayingArrays(ofHundreds hundreds: Int) throws -> OwnershipCheckedModule {
        let count = hundreds * 100
        let source = """
            func main() {
                var ints: [\(count) of Int] = .init(repeating: 0)
                ints = relay(&ints)
                print(ints[\(count - 1)])
                let trio = Trio(a: 2, b: 3, c: true)
                let row: [100 of Trio] = .init(repeating: consume trio)
                var trios: [\(hundreds) of [100 of Trio]] = .init(repeating: consume row)
                trios = relay(&trios)
                print(trios[\(hundreds - 1)][99].a)
                let pair = Pair(a: 4, b: 5)
                let couple: [2 of Pair] = .init(repeating: consume pair)
                var pairs: [\(count) of [2 of Pair]] = .init(repeating: consume couple)
                pairs = relay(&pairs)
                print(pairs[\(count - 1)][1].b)
            }
            func relay(_ a: &[\(count) of Int]) -> [\(count) of Int] {
                copy a
            }
            func relay(_ a: &[\(hundreds) of [100 of Trio]]) -> [\(hundreds) of [100 of Trio]] {
                copy a
            }
            func relay(_ a: &[\(count) of [2 of Pair]]) -> [\(count) of [2 of Pair]] {
                copy a
            }
            """
        return try executable(source + programStructs)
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
