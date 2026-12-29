import Testing
@testable import RayoDiagnostics
import RayoSource

@Diagnostics
enum SampleCode: Equatable {
    @Code(1, error: "the program has no 'main' function")
    case noMain

    @Code(2, error: "'{name}' isn't declared")
    case notDeclared(name: String)

    @Code(3, error: "expected {expected}, found {found}")
    case typeMismatch(expected: String, found: String)

    @Code(41, error: "'{name}' takes {count} argument, but the call passes {passed}: '{name}' can't take {passed}")
    case arity(name: String, count: Int, passed: Int)

    @Code(0x50, error: "'{in}' is in a loop")
    case keywordLabel(in: String)

    @Code(1_000, error: "expected '{' after '{name}', then '}' \u{41} and \"\\\" on\nanother line")
    case braces(name: String)

    @RayoDiagnostics.Code(1_001, error: "qualified")
    case qualified

    @Code(1_002, error: "a backslash, then '\\u{name}', and '{café}'")
    case edges(name: String, café: String)

    @Code(1_003, error: "expected a block '{…}'")
    case ellipsis

    @Code(1_004, error: "'{name}' has {name.count} letters, and '{name.}' and '{name.count.x}' are text")
    case letters(name: String)

    @Code(1_005, warning: "'{name}' is never read")
    case unread(name: String)
}

struct DiagnosticsTests {
    @Test("a code's message fills its placeholders with the code's values", arguments: [
        (SampleCode.noMain, "the program has no 'main' function"),
        (.notDeclared(name: "x"), "'x' isn't declared"),
        (.typeMismatch(expected: "Int", found: "Bool"), "expected Int, found Bool"),
        (.arity(name: "f", count: 1, passed: 2), "'f' takes 1 argument, but the call passes 2: 'f' can't take 2"),
        (.keywordLabel(in: "i"), "'i' is in a loop"),
        (.qualified, "qualified"),
        (.edges(name: "n", café: "c"), "a backslash, then '\\un', and 'c'"),
        (.ellipsis, "expected a block '{…}'"),
        (.letters(name: "abc"), "'abc' has 3 letters, and '{name.}' and '{name.count.x}' are text"),
    ])
    func messages(code: SampleCode, message: String) {
        #expect(code.message == message)
    }

    @Test("a brace that doesn't enclose a name, and an escape, are written as they are")
    func literalText() {
        let message = SampleCode.braces(name: "if").message
        #expect(message == "expected '{' after 'if', then '}' A and \"\\\" on\nanother line")
    }

    @Test("each code has its number", arguments: [
        (SampleCode.noMain, 1), (.notDeclared(name: "x"), 2), (.typeMismatch(expected: "", found: ""), 3),
        (.arity(name: "", count: 0, passed: 0), 41), (.keywordLabel(in: ""), 80),
        (.braces(name: ""), 1000), (.qualified, 1001), (.edges(name: "", café: ""), 1002), (.ellipsis, 1003),
        (.letters(name: ""), 1004), (.unread(name: ""), 1005),
    ])
    func numbers(code: SampleCode, number: Int) {
        #expect(code.number == number)
    }

    @Test(arguments: [(SampleCode.noMain, Severity.error), (.unread(name: "x"), .warning)])
    func `each code is an error or a warning, as its '@Code' says`(code: SampleCode, severity: Severity) {
        #expect(code.severity == severity)
    }
}

/// The range from `line`, `column` to the end of that line, in `file`.
private func range(_ line: Int, _ column: Int, in file: SourceFileID = .compiled) -> RayoSource.SourceLocation {
    RayoSource.SourceLocation(
        SourceCoordinate(line: line, column: column, offset: line * 100 + column),
        SourceCoordinate(line: line, column: 99, offset: line * 100 + 99),
        in: file,
    )
}

struct DiagnosticTests {
    @Test func `diagnostics without locations retain reporting order after source diagnostics`() {
        let first = Diagnostic(.emissionFailed(reason: "unsupported target"))
        let second = Diagnostic(.emissionFailed(reason: "invalid module"))
        let source = Diagnostic(.noMain, at: range(2, 5))
        #expect([first, source, second].inSourceOrder == [source, first, second])
    }

    @Test func `a diagnostic is shown as its position, its severity, its code and its message`() {
        let error = Diagnostic(.usedAfterMove(name: "x"), at: range(3, 5))
        let warning = Diagnostic(.unreadParameter(drop: DropStatement(.bare, dropping: "x")), at: range(3, 5))
        #expect(error.description == "3:5: error[E0302]: 'x' was moved")
        #expect(warning.description
            == "3:5: warning[E0318]: the parameter 'x' is never read; write '_ = x' to drop it")
    }

    @Test func `a list of diagnostics contains an error where any of them is one, and a warning is none`() {
        let error = Diagnostic(.usedAfterMove(name: "x"), at: range(3, 5))
        let warning = Diagnostic(.unreadParameter(drop: DropStatement(.bare, dropping: "x")), at: range(3, 5))
        #expect(![Diagnostic]().containsError)
        #expect(![warning].containsError)
        #expect([warning, error].containsError)
    }

    @Test(arguments: [
        (Diagnostic.Note.Kind.move, "2:9: note: moved here"), (.borrow, "2:9: note: borrowed here"),
        (.mutableBorrow, "2:9: note: mutably borrowed here"),
    ])
    func `a note is shown as its position and what happened there`(kind: Diagnostic.Note.Kind, text: String) {
        #expect(Diagnostic.Note(kind, at: range(2, 9)).description == text)
    }

    @Test func `a diagnostic and its notes, in order, are shown after the path of the file each lies in`() {
        let other = SourceFileID(index: 1)
        let moves = [Diagnostic.Note(.move, at: range(2, 9, in: other)), Diagnostic.Note(.move, at: range(1, 7))]
        let diagnostic = Diagnostic(.usedAfterMove(name: "x"), at: range(3, 5), notes: moves)
        #expect(diagnostic.lines(in: SourcePaths([.compiled: "main.rayo", other: "std/prelude.rayo"])) == [
            "main.rayo:3:5: error[E0302]: 'x' was moved",
            "std/prelude.rayo:2:9: note: moved here",
            "main.rayo:1:7: note: moved here",
        ])
    }

    @Test func `diagnostics in source order come file by file, the compiled file's first`() {
        let other = SourceFileID(index: 1)
        let diagnostics = [range(1, 1, in: other), range(3, 5), range(2, 1)].map { Diagnostic(.noMain, at: $0) }
        #expect(diagnostics.inSourceOrder.map(\.range) == [range(2, 1), range(3, 5), range(1, 1, in: other)])
    }
}

struct ErrorCodeTests {
    @Test("an error code is shown as 'E' and four digits", arguments: [
        (ErrorCode.notUTF8, "E0001"), (.unmatchedBrace, "E0103"), (.outsideLoop(keyword: "break"), "E0224"),
    ])
    func identifiers(code: ErrorCode, identifier: String) {
        #expect(code.identifier == identifier)
    }

    @Test(arguments: [
        (ErrorCode.usedPartlyMoved(name: "s", field: "s.hit"),
         "'s.hit' was moved out of 's', so 's' can't be used as a whole"),
        (.usedMaybePartlyMoved(name: "s", field: "s.hit"),
         "'s.hit' may have been moved out of 's', so 's' can't be used as a whole"),
    ])
    func `a use of a place a field was moved out of names the field and the place`(code: ErrorCode, message: String) {
        #expect(code.message == message)
    }

    @Test("an argument count names one argument, or several", arguments: [
        (ArgumentCount(0), "0 arguments"), (1, "1 argument"), (2, "2 arguments"),
    ])
    func argumentCounts(count: ArgumentCount, text: String) {
        #expect(count.description == text)
    }

    @Test("a found token is named by its spelling, or as a newline or the end of the file", arguments: [
        (FoundToken.token("="), "'='"), (.newline, "a newline"), (.endOfFile, "the end of the file"),
    ])
    func foundTokens(found: FoundToken, text: String) {
        #expect(found.description == text)
    }

    @Test(arguments: [
        ("$" as SourceCharacter, "'$'"), ("é", "'é'"), ("猫", "'猫'"), ("🐈", "'🐈'"), ("’", "'’'"),
        ("\u{2801}", "'\u{2801}'"),
        // Spaces and line breaks.
        ("\u{A0}", "U+00A0"), ("\u{3000}", "U+3000"), ("\u{2028}", "U+2028"), ("\u{2029}", "U+2029"),
        // Control characters, a DEL among them.
        ("\0", "U+0000"), ("\u{1B}", "U+001B"), ("\u{7F}", "U+007F"), ("\u{85}", "U+0085"),
        // Characters that act on the text beside them: joiners, marks, and those that turn its direction.
        ("\u{FEFF}", "U+FEFF"), ("\u{200B}", "U+200B"), ("\u{202E}", "U+202E"), ("\u{301}", "U+0301"),
        ("\u{FE0F}", "U+FE0F"), ("\u{E0041}", "U+E0041"),
        // A blank letter, two blank symbols, and characters that Unicode gives no look.
        ("\u{3164}", "U+3164"), ("\u{2800}", "U+2800"), ("\u{1D159}", "U+1D159"), ("\u{E000}", "U+E000"),
        ("\u{10FFFF}", "U+10FFFF"),
    ])
    func `a character is shown where it can be seen, and named by its code point elsewhere`(
        character: SourceCharacter,
        text: String,
    ) {
        #expect(character.description == text)
    }

    @Test(arguments: [(TypeName.named("Int"), "Int"), ("Shot", "Shot"), (.shadowedPrelude("Int"), "the prelude's Int")])
    func `a type is named by its name, or as the prelude's when a declaration of the file shadows it`(
        type: TypeName,
        text: String,
    ) {
        #expect(type.description == text)
    }

    @Test(arguments: [
        (TypeName.named("Int"), "the Int", "an Int", "type Int"),
        ("UInt", "the UInt", "a UInt", "type UInt"),
        ("Bool", "the Bool", "a Bool", "type Bool"),
        (.shadowedPrelude("Int"), "the prelude's Int", "the prelude's Int", "the prelude's type Int"),
    ])
    func `a type's name takes 'the', 'a' or 'an', or the word 'type', which a shadowed prelude type's fits to its own`(
        type: TypeName,
        definite: String,
        withArticle: String,
        typePhrase: String,
    ) {
        #expect(type.definite == definite)
        #expect(type.withArticle == withArticle)
        #expect(type.typePhrase == typePhrase)
    }

    @Test(arguments: [
        (ErrorCode.unusedValue(type: "Int", drop: .bare),
         "the Int value isn't used; write '_ =' before it to drop it"),
        (.unusedValue(type: .shadowedPrelude("Int"), drop: .bare),
         "the prelude's Int value isn't used; write '_ =' before it to drop it"),
        (.literalDoesntFit(type: "Int"), "the literal doesn't fit in an Int"),
        (.literalDoesntFit(type: .shadowedPrelude("Int")), "the literal doesn't fit in the prelude's Int"),
        (.voidLocal(name: "x", type: "Void"), "the local 'x' can't have type Void"),
        (.voidLocal(name: "x", type: .shadowedPrelude("Void")), "the local 'x' can't have the prelude's type Void"),
        (.voidParameter(name: "v", type: .shadowedPrelude("Void")),
         "the parameter 'v' can't have the prelude's type Void"),
        (.voidField(name: "v", type: .shadowedPrelude("Void")), "the field 'v' can't have the prelude's type Void"),
        (.missingReturnValue(type: "Int"), "'return' needs a value of type Int"),
        (.missingReturnValue(type: .shadowedPrelude("Int")), "'return' needs a value of the prelude's type Int"),
    ])
    func `a message names a type in the form its sentence needs`(code: ErrorCode, message: String) {
        #expect(code.message == message)
    }

    @Test(arguments: [
        (ErrorCode.unusedValue(type: "Enemy", drop: .consume),
         "the Enemy value isn't used; write 'consume' before it to drop it"),
        (.unusedValue(type: "Enemy", drop: .copy), "the Enemy value isn't used; write '_ = copy' before it to drop it"),
        (.assignmentBorrowsPlace(marks: PlaceMarks("e", mayMove: true, mayLend: false)),
         "an assignment can't borrow 'e'; write 'consume e' or 'copy e'"),
        (.assignmentBorrowsPlace(marks: PlaceMarks("g[0]", mayMove: false, mayLend: false)),
         "an assignment can't borrow 'g[0]'; write 'copy g[0]'"),
    ])
    func `a message about a place written bare names the marks that fit it`(code: ErrorCode, message: String) {
        #expect(code.message == message)
    }

    @Test(arguments: [
        (DropMark.bare, "the parameter 'n' is never read; write '_ = n' to drop it"),
        (.consume, "the parameter 'n' is never read; write 'consume n' to drop it"),
    ])
    func `a message about an unread parameter names the statement that drops it`(mark: DropMark, message: String) {
        #expect(ErrorCode.unreadParameter(drop: DropStatement(mark, dropping: "n")).message == message)
    }

    @Test func `a message about the result of a body that only destroys a place says where to write its type`() {
        let code = ErrorCode.resultOfDroppingBody(name: "drop", place: "item")
        #expect(code.message == "'drop' returns nothing, since its body only destroys 'item'; "
            + "write a result type after '->' to return it")
    }
}

struct MoveOnlyCauseTests {
    @Test(arguments: [
        ([], ""),
        ([.named("ticket")], "'ticket'"),
        ([.named("hand"), .named("ticket")], "'hand.ticket'"),
        ([.element], "an element"),
        ([.element, .element], "an element of an element"),
        ([.named("hand"), .named("slots"), .element, .named("ticket")], "'ticket' in an element of 'hand.slots'"),
        ([.payload(ofCase: "paid")], "the payload of '.paid'"),
        ([.named("ride"), .payload(ofCase: "paid"), .named("fare")], "'fare' in the payload of '.paid' in 'ride'"),
        ([.payload(ofCase: "paid"), .element], "an element of the payload of '.paid'"),
    ] as [([PartPath.Step], String)])
    func `a path names the innermost part first, and joins the names of fields inside one another`(
        steps: [PartPath.Step],
        text: String,
    ) {
        #expect(path(steps).description == text)
        #expect(path(steps).isEmpty == steps.isEmpty)
    }

    @Test func `a message about a move-only value names the type to blame and the path to it`() {
        let whole = MoveOnlyCause(path: path([]), type: "Ticket", reason: .optsOut)
        let part = MoveOnlyCause(path: path([.named("hand"), .element]), type: "Ticket", reason: .optsOut)
        #expect(ErrorCode.copyOfMoveOnly(type: "Ticket", cause: whole).message
            == "can't copy a Ticket, since it's declared '~Copyable'")
        #expect(ErrorCode.copyOfMoveOnly(type: "Hero", cause: part).message
            == "can't copy a Hero, since an element of 'hand' holds a Ticket, which is declared '~Copyable'")
        #expect(ErrorCode.listedCopyableIsMoveOnly(type: "Hero", cause: part).message
            == "Hero isn't copyable, since an element of 'hand' holds a Ticket, which is declared '~Copyable'")
    }

    @Test func `a message about a type with a 'deinit' names the 'deinit' as what makes it move-only`() {
        let whole = MoveOnlyCause(path: path([]), type: "Torch", reason: .declaresDeinit)
        let part = MoveOnlyCause(path: path([.named("torch")]), type: "Torch", reason: .declaresDeinit)
        #expect(ErrorCode.copyOfMoveOnly(type: "Torch", cause: whole).message
            == "can't copy a Torch, since it declares a 'deinit'")
        #expect(ErrorCode.copyOfMoveOnly(type: "Hero", cause: part).message
            == "can't copy a Hero, since 'torch' holds a Torch, which declares a 'deinit'")
    }

    /// The path that takes `steps`, the outermost first.
    private func path(_ steps: [PartPath.Step]) -> PartPath {
        var path = PartPath()
        for step in steps {
            path.append(step)
        }
        return path
    }
}
