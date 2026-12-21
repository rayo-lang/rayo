import RayoSource
import RayoSyntax
import Testing

struct FileStagesTests {
    @Test func `invalid UTF-8 reports the source file and byte before parsing`() throws {
        let id = SourceFileID(index: 2)
        let source = SourceFile(id: id, bytes: [0x61, 0xFF])

        let (file, diagnostics) = source.tokenize()
        #expect(file == nil)
        #expect(diagnostics.map(\.code) == [.notUTF8])
        let location = try #require(diagnostics.first?.range)
        #expect(location.file == id)
        #expect(location.start.offset == 1)
    }

    @Test func `a recovered tree includes lexer and parser errors in source order`() throws {
        let text = "}\nfunc f() { 18446744073709551616 }\nfunc g() {}"
        let source = SourceFile(bytes: Array(text.utf8))

        let (file, diagnostics) = source.parse()
        #expect(diagnostics.map(\.code) == [.unmatchedBrace, .literalExceeds64Bits])
        let parsed = try #require(file)
        #expect(parsed.declarations.last?.identifier?.text == "g")
    }

    @Test func `parsing retains the original text and the tokens used to build the tree`() throws {
        let text = "func f() { 0xFF /* π */ + 1_000 }"
        let id = SourceFileID(index: 4)
        let source = SourceFile(id: id, bytes: Array(text.utf8))

        let (file, lexerErrors) = source.tokenize()
        #expect(lexerErrors.isEmpty)
        let tokenized = try #require(file)
        let number = try #require(tokenized.tokens.first { $0.kind == .intLiteral(255) })
        #expect(number.location.file == id)
        #expect(tokenized.source.text(at: number.location) == "0xFF")

        let (parsed, parserErrors) = tokenized.parse()
        #expect(parserErrors.isEmpty)
        let function = try #require(parsed.declarations.first)
        #expect(parsed.tokenizedFile.source.text(at: function.location) == text)
        #expect(parsed.tokenizedFile.tokens.count == tokenized.tokens.count)
    }
}
