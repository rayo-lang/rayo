import RayoDiagnostics
import RayoSema
import Testing

/// A target of each platform `rayoc` builds for.
private let macOS = Target(platform: .macOS, architecture: .arm64)
private let linux = Target(platform: .linux, architecture: .x86_64)
private let windows = Target(platform: .windows, architecture: .x86_64)

/// The error a call of the undeclared `taken()` reports, which marks the branch that holds it as the one checked.
private let taken = ErrorCode.notDeclared(name: "taken")

struct StaticIfTests {
    @Test(arguments: [
        (macOS, [ErrorCode]()), (linux, []), (windows, [.typeMismatch(expected: .named("Int"), found: .named("Bool"))]),
    ])
    func `at the top level, a function declared in each branch under one name is the target's`(
        target: Target, expected: [ErrorCode],
    ) {
        let source = """
            static if target.platform == .windows {
                func f() -> Bool { true }
            } else {
                func f() -> Int { 1 }
            }
            func main() {
                let x: Int = f()
            }
            """
        #expect(errors(source, for: target) == expected)
    }

    @Test(arguments: [(macOS, "1"), (linux, "2"), (windows, "3")])
    func `'else static if' chains keep the first branch whose condition holds`(target: Target, kept: String) {
        let source = """
            static if target.platform == .macOS {
                func one() {}
            } else static if target.platform == .linux {
                func two() {}
            } else {
                func three() {}
            }
            func main() {
                one()
                two()
                three()
            }
            """
        let undeclared = ["one", "two", "three"].enumerated().filter { "\($0.offset + 1)" != kept }
        #expect(errors(source, for: target) == undeclared.map { .notDeclared(name: $0.element) })
    }

    @Test(arguments: [
        ("target.platform == .macOS", [true, false, false]),
        ("target.platform == .linux", [false, true, false]),
        ("target.platform == .windows", [false, false, true]),
        (".windows == target.platform", [false, false, true]),
        ("target.platform != .windows", [true, true, false]),
        ("!(target.platform == .windows)", [true, true, false]),
        ("target.platform == .macOS || target.platform == .linux", [true, true, false]),
        ("target.platform != .macOS && target.platform != .windows", [false, true, false]),
        (
            "!(target.platform == .macOS || target.platform == .linux) && !!(target.platform != .macOS)",
            [false, false, true],
        ),
        ("((target.platform == .linux))", [false, true, false]),
    ])
    func `a condition compares 'target.platform' with a platform, and joins comparisons with '!', '&&' and '||'`(
        condition: String, holds: [Bool],
    ) {
        for (target, holds) in zip([macOS, linux, windows], holds) {
            let source = mainSource("static if \(condition) {\n    taken()\n}")
            #expect(errors(source, for: target) == (holds ? [taken] : []), "on \(target.platform)")
        }
    }

    @Test(arguments: [macOS, linux, windows])
    func `in a function's body, the taken branch is checked, and its locals are in scope inside it alone`(
        target: Target,
    ) {
        let source = mainSource("""
            static if target.platform == .windows {
                let x = 1
                print(x)
            } else {
                let y = true
                print(y)
            }
            print(x)
            print(y)
            """)
        #expect(errors(source, for: target) == [.notDeclared(name: "x"), .notDeclared(name: "y")])
    }

    @Test func `the untaken branch may name functions and types that aren't declared`() {
        let source = """
            static if target.platform == .windows {
                func close(_ handle: HANDLE) -> BOOL { CloseHandle(handle) }
            }
            func main() {
                static if target.platform == .windows {
                    let handle: HANDLE = GetStdHandle(STD_OUTPUT_HANDLE)
                    undeclared(handle)
                }
            }
            """
        #expect(errors(source, for: macOS) == [])
        #expect(errors(source, for: linux) == [])
        #expect(errors(source, for: windows).contains(.notAType(name: "HANDLE")))
    }

    @Test func `a syntax error in the untaken branch is still reported`() {
        let source = """
            static if target.platform == .windows {
                func f() { copy }
            }
            func main() {
                static if target.platform == .windows { copy }
            }
            """
        #expect(errors(source, for: macOS) == Array(repeating: .missingCopiedName(found: .token("}")), count: 2))
    }

    @Test func `a condition in the untaken branch is never read`() {
        let source = mainSource("""
            static if target.platform == .windows {
                static if true {}
            } else static if target.platform == .linux {
                static if true {}
            }
            """)
        #expect(errors(source, for: macOS) == [])
    }

    @Test(arguments: [
        ("x > 0", "x > 0"), ("true", "true"), ("target.platform", "target.platform"),
        ("target.arch == .arm64", "target.arch == .arm64"),
        ("target.platform == target.platform", "target.platform == target.platform"),
        ("target.platform == .linux && f()", "f()"), ("!true", "true"),
        ("true && target.platform == .macOS", "true"), ("true || target.platform == .macOS", "true"),
        ("target.platform < .linux", "target.platform < .linux"),
    ])
    func `any other condition is an error that says what a condition reads`(condition: String, covered: String) {
        let source = mainSource("let x = 1\nstatic if \(condition) {}\n_ = x")
        let reported = diagnostics(source, for: macOS)
        #expect(reported.map(\.code) == [.unsupportedStaticCondition])
        #expect(coveredText(reported, in: source) == [covered])
        #expect(ErrorCode.unsupportedStaticCondition.message
            == "'static if' can only compare 'target.platform' with a platform by '==' or '!=', "
                + "joined by '!', '&&' and '||'")
    }

    @Test(arguments: ["&&", "||"], ["target.platform == .macOS", "target.platform != .macOS"])
    func `an untestable right operand of '&&' or '||' is reported whatever the left one gives`(
        joiner: String, left: String,
    ) {
        let source = mainSource("static if \(left) \(joiner) true {}")
        let reported = diagnostics(source, for: macOS)
        #expect(reported.map(\.code) == [.unsupportedStaticCondition])
        #expect(coveredText(reported, in: source) == ["true"])
    }

    @Test func `a platform that isn't one of the three is an error that names the three`() {
        let source = mainSource("static if target.platform == .ps5 {}")
        let reported = diagnostics(source, for: macOS)
        #expect(reported.map(\.description) == [
            "2:30: error[E0411]: '.ps5' isn't a platform; rayoc builds for '.macOS', '.linux' and '.windows'",
        ])
        #expect(coveredText(reported, in: source) == [".ps5"])
    }

    @Test(arguments: [macOS, linux, windows])
    func `each condition of an 'else static if' chain is checked, whichever branch the target takes`(target: Target) {
        let chain = """
            static if target.platform == .macOS {
            } else static if target.platform == .ps5 {
            } else static if true {
            } else {
            }
            """
        #expect(errors(chain + "\nfunc main() {}", for: target) == [.unknownPlatform(name: "ps5")])
        #expect(errors(mainSource(chain), for: target) == [.unknownPlatform(name: "ps5")])

        let unsupported = "static if target.platform == .linux {} else static if true {}"
        #expect(errors(unsupported + "\nfunc main() {}", for: target) == [.unsupportedStaticCondition])
        #expect(errors(mainSource(unsupported), for: target) == [.unsupportedStaticCondition])
    }

    @Test(arguments: [
        ("struct A", "func A() {}", "let q = A", ErrorCode.typeAsValue(name: "A")),
        ("struct A", "func A() {}", "A = 3", .assignToType(name: "A")),
        ("struct A { static func zero() -> Int { 0 } }", "func A() {}", "let b: Bool = A.zero()",
            .typeMismatch(expected: "Bool", found: "Int")),
        ("func A() {}", "struct A", "let q = A", .functionAsValue(name: "A")),
        ("func A() {}", "struct A", "A = 3", .assignToFunction(name: "A")),
    ])
    func `a use of a kept name, other than a call, finds the kind that is kept, whatever a failed 'static if' declares`(
        kept: String,
        unresolved: String,
        use: String,
        expected: ErrorCode,
    ) {
        let source = "\(kept)\nstatic if true {\n\(unresolved)\n}\nfunc main() {\n\(use)\n}"
        #expect(errors(source, for: macOS) == [.unsupportedStaticCondition, expected])
    }

    @Test func `a top-level 'static if' whose condition fails keeps neither branch, and its names report nothing`() {
        let source = """
            static if true {
                func f() {}
                struct S
            } else {
                func main() {}
            }
            func g(_ s: S) {
                f()
            }
            """
        #expect(errors(source, for: macOS) == [.unsupportedStaticCondition])
    }

    @Test func `a body's 'static if' whose condition fails is reported once`() {
        let source = mainSource("static if target.platform == .ps5 {\n    taken()\n} else {\n    taken()\n}")
        #expect(errors(source, for: macOS) == [.unknownPlatform(name: "ps5")])
    }

    @Test(arguments: [(macOS, [ErrorCode]()), (windows, [.missingReturn(signature: "f()")])])
    func `a run goes where the taken branch goes`(target: Target, expected: [ErrorCode]) {
        let source = """
            func f() -> Int {
                while true {
                    static if target.platform == .windows {
                        break
                    } else {
                        return 1
                    }
                }
            }
            func main() {}
            """
        #expect(errors(source, for: target) == expected)
    }

    @Test func `a body that returns in the taken branch needs no 'return' after it`() {
        let source = """
            func f() -> Int {
                static if target.platform == .windows {
                    print(1)
                } else {
                    return 1
                }
            }
            func main() {}
            """
        #expect(errors(source, for: macOS) == [])
        #expect(errors(source, for: windows) == [.missingReturn(signature: "f()")])
    }
}
