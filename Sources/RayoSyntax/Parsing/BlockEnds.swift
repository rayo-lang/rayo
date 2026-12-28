/// Where the blocks in a file end, and what shows that a brace is missing or is one too many.
struct BlockEnds {
    /// At the index of each `{`, the index of its `}`. Every other token has nil, and so has each `{` in a function
    /// that leaves a block open, since nothing says which of them isn't closed.
    let closing: [Int?]

    /// The `func`, `deinit`, `struct`, `enum` or `static if`, by its index, of each declaration that begins inside a
    /// function that lacks a `}`. A declaration stands in no function, so the function ends before it.
    let declarationsInOpenFunctions: Set<Int>

    /// The keyword, or `static if`, by its index, of each declaration outside any type before which a type that lacks
    /// its `}` ends.
    let declarationsAfterOpenTypes: Set<Int>

    /// Each `}`, by its index, that would end a function or a type before its last statements or members, since a `}`
    /// in it or this one is one too many. `closing` gives the `}` that ends it.
    let earlyEnds: Set<Int>

    /// The `struct` or `enum`, by its index, of each type that has members and lacks the `{` before them.
    let typesWithoutBrace: Set<Int>

    /// What comes after each token.
    let ahead: LookAhead

    /// How many `}`s have no `{`, less those that the parser has found the reason for: it reported the `}`, or the `{`
    /// that is missing before it.
    var strayCount: Int

    /// Reads the braces among `tokens`, which end with the end-of-file marker. `closers` holds what closes each opening
    /// bracket.
    init(_ tokens: borrowing Span<Token>, closers: borrowing Span<Int?>) {
        ahead = LookAhead(tokens, closers: closers)
        let unmatchedCount = Self.countStrayBraces(tokens, closers: closers)

        // Match each brace, in source order.
        var scan = BlockScan(count: tokens.count, strayCount: unmatchedCount)
        for index in tokens.indices {
            // Take in what the token begins, opens or closes.
            let column = ahead.beginsDeclarations[index] ? tokens.declarationColumn(at: index) : nil
            if ahead.beginsDeclarations[index] {
                scan.readDeclaration(tokens[index], at: index, column: column)
            } else if tokens[index].isPunct(.rbrace) {
                let next = ahead.item[index + 1]
                let isBeforeStatement = !tokens.startsItem(at: next) && ahead.endsBeforeDeclaration[next]
                scan.readClosingBrace(at: index, isBeforeStatement: isBeforeStatement && !tokens[next].isPunct(.rbrace))
            } else if tokens[index].isPunct(.lbrace) {
                // A block that holds nothing counts as indented.
                let content = tokens[ahead.item[index + 1]]
                let contentColumn = content.isPunct(.rbrace) ? .max : content.location.start.column
                scan.readOpeningBrace(at: index, isClosed: closers[index] != nil, contentColumn: contentColumn)
            } else if tokens[index].endsStatement {
                scan.readStatementEnd()
            }

            // A `static if` or a line in the type's own column shows that the last type has ended.
            if tokens.startsStaticIf(at: index) {
                scan.readStaticIf()
            }
            if tokens.startsLine(at: index), !tokens[index].endsStatement {
                scan.readLine(startingAt: tokens[index].location.start.column)
            }

            // A member of a type, or a `self`, outside any type shows that the last type ended too early. The
            // indentation of any other function tells whether it is a method.
            if tokens.beginsMember(at: index) {
                scan.reopenType(isAtMember: true)
            } else if tokens.namesType(at: index) {
                scan.reopenType(isAtMember: false)
            } else if tokens[index].isKeyword(.func), let column {
                scan.readFunction(startingAt: column)
            }
        }
        scan.finish()

        // Keep what it found.
        closing = scan.closing
        strayCount = unmatchedCount + scan.freedCount
        declarationsInOpenFunctions = scan.declarationsInOpenFunctions
        declarationsAfterOpenTypes = scan.declarationsAfterOpenTypes
        earlyEnds = scan.earlyEnds
        typesWithoutBrace = scan.typesWithoutBrace
    }

    /// How many `}`s among `tokens` have no `{`.
    private static func countStrayBraces(_ tokens: borrowing Span<Token>, closers: borrowing Span<Int?>) -> Int {
        var count = 0
        for index in tokens.indices {
            if tokens[index].isPunct(.rbrace) {
                count += 1
            } else if tokens[index].isPunct(.lbrace), closers[index] != nil {
                count -= 1
            }
        }
        return count
    }
}

/// Matches the braces in a file's tokens, one token after another.
private struct BlockScan: ~Copyable {
    /// A declaration whose header is being read, so the next `{` opens its body.
    private enum Header {
        /// A function or a `deinit`, by the column where it starts its line.
        case function(column: Int?)
        /// A type outside any block, by the index of its keyword.
        case type(Int)
    }

    /// How a type outside any block ended, as far as the scan has read.
    private enum TypeEnd {
        case withoutBody(keyword: Int)
        case brace(Int, opening: Int)
    }

    var closing: [Int?]
    var declarationsInOpenFunctions: Set<Int> = []
    var declarationsAfterOpenTypes: Set<Int> = []
    var earlyEnds: Set<Int> = []
    var typesWithoutBrace: Set<Int> = []

    /// The blocks that are still open, innermost last, and those of them that are the body of a function or a `deinit`.
    private var open: [Int] = []
    private var bodies: [Int] = []

    /// How many `{`s before the current token are never closed, less those of the functions found to lack a `}`.
    private var unclosedCount = 0
    /// How many `}`s have no `{`, less those whose place is found.
    private var strayCount: Int
    /// How many `}`s lose their `{`, since the block it opens ends before them, at a declaration.
    private(set) var freedCount = 0

    private var header: Header?
    /// The column of the outermost function that is open, where it starts its line and its statements are indented in
    /// it.
    private var bodyColumn: Int?
    /// The body of the type that is open outside any other block.
    private var typeBody: Int?
    /// The end of the last type outside any block, where no type follows it yet.
    private var lastTypeEnd: TypeEnd?
    /// The column of the keyword of the last type outside any block, or nil once a line that isn't indented in the type
    /// follows it.
    private var typeColumn: Int?
    /// Whether the last type outside any block has a body whose members, if any, are indented in it.
    private var isTypeIndented = false

    init(count: borrowing Int, strayCount: borrowing Int) {
        closing = Array(repeating: nil, count: copy count)
        self.strayCount = copy strayCount
    }

    /// Takes in `keyword`, at `index`, which begins a declaration that starts its line at `column`, or in the middle
    /// of a line.
    mutating func readDeclaration(_ keyword: borrowing Token, at index: borrowing Int, column: borrowing Int?) {
        // End what lacks a `}` before the declaration.
        endOpenFunctions(before: index, column: column)
        endOpenType(before: index, column: column)

        // Read the header.
        if keyword.isKeyword(.func) || keyword.isKeyword(.deinit) {
            header = .function(column: copy column)
        } else if open.isEmpty, !keyword.isKeyword(.static) {
            header = .type(copy index)
            typeColumn = keyword.location.start.column
            isTypeIndented = false
        } else {
            header = nil
        }
    }

    /// Takes in a `static if`. No type holds one, so the last type outside any block has ended before it.
    mutating func readStaticIf() {
        if open.isEmpty {
            header = nil
            lastTypeEnd = nil
        }
    }

    /// Takes in a line that starts at `column` with something other than a `}`. Outside any block, it shows that the
    /// last type has ended where it isn't indented in the type, unless the type's header goes on in it.
    mutating func readLine(startingAt column: borrowing Int) {
        if case .type = header {
            return
        }
        if open.isEmpty, column <= typeColumn ?? 0 {
            typeColumn = nil
        }
    }

    /// Takes in a function that starts its line at `column`. Outside any block, it is a method of the last type where
    /// it is indented in the type, and nothing that isn't comes between them.
    mutating func readFunction(startingAt column: borrowing Int) {
        if open.isEmpty, column > typeColumn ?? .max {
            reopenType(isAtMember: true)
        }
    }

    /// Goes back into the last type outside any block, whose `}`, or whose header without a `{`, came too early. The
    /// functions read since are its methods. `isAtMember` says whether a member shows it, and not a `self` in one.
    mutating func reopenType(isAtMember: borrowing Bool) {
        // Only a `self` may stand in a function. A member there is misplaced, and shows nothing. Nor does a `self`
        // below a type whose members are indented, once a line that isn't has followed it.
        let isBelowType = isTypeIndented && typeColumn == nil
        let isInMember = copy isAtMember ? open.isEmpty : open.first == bodies.first && !isBelowType
        guard strayCount > 0, isInMember, let end = lastTypeEnd else {
            return
        }
        lastTypeEnd = nil
        strayCount -= 1

        // The type's body lies around every block that is open now.
        switch end {
        case .withoutBody(let keyword):
            typesWithoutBrace.insert(keyword)
            typeBody = keyword
            open.insert(keyword, at: 0)
        case .brace(let brace, let opening):
            earlyEnds.insert(brace)
            typeBody = opening
            open.insert(opening, at: 0)
        }
    }

    /// Takes in the `{` at `index`. `isClosed` says whether some `}` closes it, and `contentColumn` where the first
    /// token of what it holds starts.
    mutating func readOpeningBrace(
        at index: borrowing Int,
        isClosed: borrowing Bool,
        contentColumn: borrowing Int,
    ) {
        // The first brace after a header opens the body.
        switch header {
        case .function(let column):
            if bodies.isEmpty {
                bodyColumn = contentColumn > column ?? .max ? column : nil
            }
            bodies.append(copy index)
        case .type:
            typeBody = copy index
            lastTypeEnd = nil
            isTypeIndented = contentColumn > typeColumn ?? 0
        case nil:
            break
        }
        header = nil
        open.append(copy index)
        unclosedCount += copy isClosed ? 0 : 1
    }

    /// Takes in the end of a statement or a header. A declaration without a body ends there.
    mutating func readStatementEnd() {
        if case .type(let keyword) = header {
            lastTypeEnd = .withoutBody(keyword: keyword)
        }
        header = nil
    }

    /// Takes in the `}` at `index`, which closes the innermost block. `isBeforeStatement` says whether what follows is
    /// a statement of a block that another `}` ends.
    mutating func readClosingBrace(at index: borrowing Int, isBeforeStatement: borrowing Bool) {
        // One that closes nothing is passed over, and no type goes on past it.
        header = nil
        guard let opening = open.last else {
            strayCount -= 1
            lastTypeEnd = nil
            return
        }

        // A function goes on where statements follow it.
        if copy isBeforeStatement, strayCount > 0, bodies == [opening] {
            strayCount -= 1
            earlyEnds.insert(copy index)
            return
        }

        // Any other block ends here.
        open.removeLast()
        closing[opening] = copy index
        if bodies.last == opening {
            bodies.removeLast()
        }
        if typeBody == opening {
            typeBody = nil
            lastTypeEnd = .brace(copy index, opening: opening)
        }
    }

    /// Gives up on the blocks still open at the end of the file, which are never closed.
    mutating func finish() {
        if let first = open.first {
            leaveOpen(first..<closing.count)
        }
    }

    /// Ends the functions still open at the declaration at `index`, where a `{` before it is never closed, or the
    /// declaration starts its line at a `column` that isn't indented in them. Any other declaration is misplaced, and
    /// the function goes on after it.
    private mutating func endOpenFunctions(before index: borrowing Int, column: borrowing Int?) {
        let isIndented = copy column ?? .max > bodyColumn ?? 0
        guard let body = bodies.first, unclosedCount > 0 || !isIndented else {
            return
        }

        // None of the functions is open any more.
        endBlocks(from: body, before: index, isIndented: isIndented)
        bodies.removeAll()
        declarationsInOpenFunctions.insert(copy index)
    }

    /// Ends the type that is open at the declaration at `index`, where a `{` before it is never closed and the type's
    /// members are indented in it, but the declaration, which starts its line at `column`, isn't.
    private mutating func endOpenType(before index: borrowing Int, column: borrowing Int?) {
        let isIndented = copy column ?? .max > typeColumn ?? 0
        guard let body = typeBody, open == [body], isTypeIndented, !isIndented, unclosedCount > 0 else {
            return
        }

        // No type goes on past the declaration.
        endBlocks(from: body, before: index, isIndented: isIndented)
        typeBody = nil
        lastTypeEnd = nil
        declarationsAfterOpenTypes.insert(copy index)
    }

    /// Ends the block that opens at `opening`, and those still open in it, before the declaration at `index`.
    /// `isIndented` says whether the declaration is indented in the first of them, or starts no line.
    private mutating func endBlocks(
        from opening: borrowing Int,
        before index: borrowing Int,
        isIndented: borrowing Bool,
    ) {
        // Each block accounts for a `{` that is never closed.
        let count = open.count
        leaveOpen(opening..<index)
        let endedCount = count - open.count
        let foundCount = min(endedCount, unclosedCount)
        unclosedCount -= foundCount

        // Where there are fewer of those, some later `}` has no `{`. An indented declaration may stand in one of the
        // blocks, which that `}` closes.
        if !isIndented {
            strayCount += endedCount - foundCount
            freedCount += endedCount - foundCount
        }
    }

    /// Gives up on the blocks that open among `tokens`, the first of which is never closed.
    private mutating func leaveOpen(_ tokens: borrowing Range<Int>) {
        // A brace after them closes a block around them.
        while let last = open.last, last >= tokens.lowerBound {
            open.removeLast()
        }

        // Which of those inside were closed is unknown.
        for index in copy tokens {
            closing[index] = nil
        }
    }
}

extension Span<Token> {
    /// The index of the first token that is neither a newline nor a `;`, from the one at `start` on.
    func firstToken(from start: borrowing Int) -> Int {
        var index = copy start
        while self[index].kind == .newline || self[index].isPunct(.semicolon) {
            index += 1
        }
        return index
    }

    /// Whether the token at `index` starts a declaration, an enum's cases, or a `static if` of declarations.
    func startsItem(at index: borrowing Int) -> Bool {
        startsStaticIf(at: index) ? beginsStaticIfOfDeclarations(at: index) : self[index].startsItem
    }

    /// Whether the token at `index` is the `static` of a `static if` whose first branch starts with a declaration.
    func beginsStaticIfOfDeclarations(at index: borrowing Int) -> Bool {
        guard startsStaticIf(at: index) else {
            return false
        }

        // Find what the `{` of the branch holds.
        var opening = index + 1
        while !self[opening].isPunct(.lbrace), !self[opening].endsStatement {
            opening += 1
        }
        return beginsStaticIfOfDeclarations(at: index, holding: firstToken(from: Swift.min(opening + 1, count - 1)))
    }

    /// Whether the token at `index` is the `static` of a `static if` whose first branch starts with a declaration, at
    /// `first`. A `static if` there may hold either.
    func beginsStaticIfOfDeclarations(at index: borrowing Int, holding first: borrowing Int) -> Bool {
        guard startsStaticIf(at: index), !startsStaticIf(at: first) else {
            return false
        }
        return self[first].startsItem
    }

    fileprivate func startsStaticIf(at index: borrowing Int) -> Bool {
        self[index].isKeyword(.static) ? self[index + 1].isKeyword(.if) : false
    }

    /// The column where the declaration starts whose keyword is at `index`, its modifiers included, or nil where
    /// something else comes before it in its line.
    fileprivate func declarationColumn(at index: borrowing Int) -> Int? {
        let start = declarationStart(at: index)
        return startsLine(at: start) ? self[start].location.start.column : nil
    }

    /// Whether the token at `index` is the first in its line.
    fileprivate func startsLine(at index: borrowing Int) -> Bool {
        let previous = self[Swift.max(index - 1, 0)]
        return index == 0 ? true : previous.location.start.line < self[index].location.start.line
    }

    /// Whether the token at `index` begins what only a type holds, aside from its modifiers: a `deinit`, a method that
    /// has a modifier, or the `case`s of an enum.
    fileprivate func beginsMember(at index: borrowing Int) -> Bool {
        guard index > 0, case .keyword(let keyword) = self[index].kind else {
            return false
        }
        let previous = self[index - 1]
        return switch keyword {
        case .deinit,
            .case:
            previous.endsStatement
        case .func:
            previous.isKeyword(.mutating) || previous.isKeyword(.consuming) || previous.isKeyword(.static)
        default:
            false
        }
    }

    /// Whether the token at `index` is a `self` or `Self` that is neither a member nor a label.
    fileprivate func namesType(at index: borrowing Int) -> Bool {
        let token = self[index]
        guard index > 0, token.isKeyword(.`self`) || token.isKeyword(.Self) else {
            return false
        }
        let next = self[index + 1]
        return !self[index - 1].isPunct(.dot) && !next.isPunct(.colon)
    }
}
