import Testing
import RayoDiagnostics
import RayoIR
import RayoOwnership
import RayoSema
import RayoSyntax

/// A target of each platform `rayoc` builds for.
private let targets = [
    Target(platform: .macOS, architecture: .arm64), Target(platform: .linux, architecture: .x86_64),
    Target(platform: .windows, architecture: .x86_64),
]

/// The errors that parsing `source`, checking it for `target`, and running the ownership checks on its IR report, in
/// source order.
private func errors(_ source: String, for target: Target) -> [ErrorCode] {
    let (file, syntaxErrors) = Parser.parse(source)
    let checked = Checker.check(file, for: target)
    let ownershipErrors = OwnershipChecker.check(Lowering.lower(checked.program)).errors.values.joined()
    return (syntaxErrors + checked.diagnostics + ownershipErrors).inSourceOrder.map(\.code)
}

struct StaticIfTests {
    @Test(arguments: targets)
    func `a local or a parameter that only one platform's branch reads is read on every target`(target: Target) {
        let source = """
            func show(_ n: Int) {
                static if target.platform == .windows {
                    print(n)
                }
            }
            func main() {
                let x = 1
                static if target.platform == .linux {
                } else static if target.platform == .macOS {
                    print(x)
                }
                show(2)
            }
            """
        #expect(errors(source, for: target) == [])
    }

    @Test(arguments: targets)
    func `an untaken branch reads what a local holds where the 'static if' stands`(target: Target) {
        let source = mainSource("""
            var x = 1
            x = 2
            static if target.platform == .windows {
                print(x)
            } else {
                print(x)
            }
            """)
        #expect(errors(source, for: target) == [.unreadValue(name: "x")])
    }

    @Test func `the place an untaken branch assigns isn't read, but a compound assignment's place and an index are`() {
        let source = mainSource("""
            var assigned = 1
            var added = 1
            var array = [1, 2]
            let index: UInt = 0
            static if target.platform == .windows {
                assigned = 2
                added += 1
                array[index] = 3
            }
            """)
        #expect(errors(source, for: targets[0]) == [.unreadValue(name: "assigned"), .unreadValue(name: "array")])
    }

    @Test func `a name an untaken branch declares is its own local after the declaration, the outer one before`() {
        let declaredFirst = mainSource("""
            let y = 3
            static if target.platform == .windows {
                let y = 4
                if true {
                    print(y)
                }
            }
            """)
        #expect(errors(declaredFirst, for: targets[0]) == [.unreadValue(name: "y")])

        let readFirst = mainSource("""
            let y = 3
            static if target.platform == .windows {
                print(y)
                let y = 4
                print(y)
            }
            """)
        #expect(errors(readFirst, for: targets[0]) == [])
    }

    @Test func `a pointer that an untaken branch assigns through is read`() {
        let source = mainSource("""
            var x = 1
            let p = unsafe ptr(to: mutable x)
            static if target.platform == .windows {
                unsafe { p.pointee = 2 }
            }
            """)
        #expect(errors(source, for: targets[0]) == [])
    }

    @Test func `an untaken branch's read is no use of the value, so the local needs none there`() {
        let source = mainSource("""
            let x: Int
            static if target.platform == .windows {
                x = 1
                print(x)
            } else {
                x = 2
            }
            print(x)
            """)
        #expect(errors(source, for: targets[0]) == [])
    }
}

/// The source of a program whose `main` runs `body`.
private func mainSource(_ body: String) -> String {
    "func main() {\n\(body)\n}"
}
