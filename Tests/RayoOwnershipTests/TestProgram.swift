import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import Testing

/// The declarations that follow each test's source: the structs `Shot` and `Hit`, and functions that borrow their
/// arguments. `double` gives back twice its argument, `change` may change its first, and `kept` gives back a pointer to
/// the place it is lent, which it may keep.
///
/// They come after the test's source, so the lines a test's errors are on are the lines of its own text.
private let declarations = """
    struct Shot(var range: Int, var hit: Hit)
    struct Hit(var damage: Int)
    func show(_ n: &Int) {}
    func show(_ h: &Hit) {}
    func show(_ s: &Shot) {}
    func g(_ a: &Int, _ b: &Int) {}
    func double(_ n: &Int) -> Int { n * 2 }
    func change(_ a: mutable &Int, _ b: &Int) {}
    func change(_ a: mutable &Int, _ b: &Hit) {}
    func kept(_ x: mutable &Int) -> *Int { unsafe ptr(to: x) }
    """

/// The program of `source`, followed by the declarations every test sees, parsed, checked and lowered.
func program(of source: String) throws -> IRProgram {
    do {
        return try lowered(source + "\n" + declarations)
    } catch {
        // Every test's source checks, so a failure shows what rejected it.
        Issue.record("the source doesn't check: \(error.diagnostics.map(\.description))")
        throw error
    }
}

extension IRProgram {
    /// The ID of the function `name` of the test's source, such as `main()` or `f(_: &Int)`.
    func function(named name: String) throws -> FunctionID {
        try #require(functions.ids.first { functions[$0].qualifiedName == "main.\(name)" })
    }
}
