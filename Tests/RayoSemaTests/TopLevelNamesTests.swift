@testable import RayoSema
import RayoSyntax
import RayoSyntaxTestSupport
import Testing

/// The names of the declarations that `source` keeps when compiled for the host.
private func names(of source: String) -> TopLevelNames {
    let topLevel = TopLevelDeclarations(of: parseSource(source).file.items, for: .host, reporting: ErrorList())
    return TopLevelNames(of: topLevel.kept)
}

struct TopLevelNamesTests {
    @Test(arguments: [
        ("struct S", TopLevelNames.Kind.type),
        ("func S() {}", .functions),
        ("struct S\nfunc S() {}", .type),
        ("func S() {}\nstruct S", .functions),
        ("func S() {}\nstruct S\nfunc S(_ x: Int) {}", .functions),
        ("struct S\nfunc S() {}\nstruct S", .type),
    ])
    func `a name belongs to the kind, type or function, that declares it first`(
        source: String, kind: TopLevelNames.Kind,
    ) {
        #expect(names(of: source).kind(of: "S") == kind)
    }

    @Test func `a name that no type or function declares belongs to neither`() {
        #expect(names(of: "func f() {}\nstruct T").kind(of: "S") == nil)
    }

    @Test(arguments: [
        ("struct S\nstruct S", ["S"]),
        ("struct S\nfunc S() {}", ["S"]),
        ("func S() {}\nstruct S", ["S"]),
        ("func S() {}\nfunc S(_ x: Int) {}\nstruct T", []),
        ("struct _\nfunc _() {}", []),
    ])
    func `a type contests its name with another type and with a function, and functions share theirs`(
        source: String,
        contested: [String],
    ) {
        #expect(names(of: source).contested.sorted() == contested)
    }
}
