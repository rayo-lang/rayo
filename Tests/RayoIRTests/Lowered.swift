import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import RayoSyntax
import SnapshotTesting
import Testing

/// Lowers `source`, which sees `prelude` in place of std's, and expects the IR's text to be the snapshot `name.ir`.
func expectLowering(
    of source: String, toMatch name: String, seeing prelude: ParsedFile = emptyPrelude,
    sourceLocation: Testing.SourceLocation = #_sourceLocation,
) throws {
    let program = try lowered(source, seeing: prelude)
    let text = IRPrinter.text(of: program)
    Snapshot("\(name).ir").expect(text, sourceLocation: sourceLocation)
}

/// Lowers a `main` whose body is `body`, which sees `prelude` in place of std's, and expects the IR's text to be the
/// snapshot `name.ir`.
func expectLowering(
    ofMain body: String, toMatch name: String, seeing prelude: ParsedFile = emptyPrelude,
    sourceLocation: Testing.SourceLocation = #_sourceLocation,
) throws {
    try expectLowering(of: "func main() {\n\(body)\n}", toMatch: name, seeing: prelude, sourceLocation: sourceLocation)
}

extension IRModule {
    /// The body of the function at `index` among those that the module declares, leaving out its prelude's.
    func body(at index: Int) -> IRBody {
        // A test asks only for the body of a function its source writes, which has one.
        let id = functions.ids(listingFirst: name)[index]
        guard let body = bodies[id] else {
            preconditionFailure("function \(index) has no body")
        }
        return body
    }

    /// The body of the function whose qualified name is `name`, such as `main.f(_: Int)`.
    func body(of name: String) throws -> IRBody {
        let id = try #require(functions.ids.first { functions[$0].qualifiedName == name })
        return try #require(bodies[id])
    }
}
