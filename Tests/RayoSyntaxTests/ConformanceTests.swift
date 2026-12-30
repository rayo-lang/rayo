import RayoDiagnostics
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

struct ConformanceTests {
    @Test(arguments: [
        ("struct S: Copyable", ["Copyable"]),
        ("struct S(let a: Int): ~Copyable", ["~Copyable"]),
        ("struct S(let a: Int): Copyable, ~Copyable {\n    func f() {}\n}", ["Copyable", "~Copyable"]),
        ("struct S: Copyable,\n    Hashable {}", ["Copyable", "Hashable"]),
        ("enum E: ~Copyable { case a }", ["~Copyable"]),
        ("enum E: Copyable, Copyable { case a }", ["Copyable", "Copyable"]),
        ("struct S(let a: Int) {}", []),
        ("enum E { case a }", []),
        ("extension S: Copyable, ~Hashable {}", ["Copyable", "~Hashable"]),
    ] as [(String, [String])])
    func `a type or an extension lists the protocols after its ':', each with the '~' that opts out of it`(
        declaration: String,
        written: [String],
    ) throws {
        let (file, diagnostics) = parseSource(declaration + "\nfunc next() {}")
        #expect(diagnostics.isEmpty)
        #expect(file.declarations.last?.name == "next")

        // Each covers its '~' and its protocol's name.
        let conformances = try #require(file.declarations.first.flatMap(conformances(of:)))
        #expect(conformances.map { file.source.text(at: $0.location) } == written)
        #expect(conformances.map(\.isOptOut) == written.map { $0.hasPrefix("~") })
        #expect(conformances.map(\.type.spelling) == written.map { $0.replacing("~", with: "") })
    }

    @Test(arguments: [
        ("struct S: {\n    func f() {}\n}", FoundToken.token("{")),
        ("struct S(let a: Int):", .newline),
        ("struct S: ~", .newline),
        ("struct S: Copyable, {\n    func f() {}\n}", .token("{")),
        ("struct S: unsafe Synchronized", .token("unsafe")),
        ("enum E: { case a }", .token("{")),
        ("enum E: ~~Copyable { case a }", .token("~")),
    ])
    func `a list that lacks a protocol is one error, and leaves the next declaration intact`(
        declaration: String,
        found: FoundToken,
    ) {
        let (file, diagnostics) = parseSource(declaration + "\nfunc next() {}")
        #expect(diagnostics.map(\.code) == [.missingType(found: found)])
        #expect(file.declarations.map(\.name) == [declaration.contains("struct") ? "S" : "E", "next"])
    }
}

/// The protocols that `declaration` lists, or nil where it is of a kind that lists none.
private func conformances(of declaration: Declaration) -> [Conformance]? {
    switch declaration.kind {
    case .structure(let type):
        type.conformances
    case .enumeration(let type):
        type.conformances
    case .extension(let parsed):
        parsed.conformances
    case .function,
        .initializer,
        .deinitializer,
        .failed,
        .failedExtension:
        nil
    }
}
