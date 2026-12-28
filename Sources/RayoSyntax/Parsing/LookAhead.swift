/// What comes after each token of a file. It is found in one pass, so looking ahead from many tokens walks none twice.
/// Each array holds an answer at each token's index.
struct LookAhead {
    /// The index of the first `{` or end of a statement from the token on.
    private(set) var openingOrEnd: [Int]

    /// The index of the first token from the token on that is neither a newline nor a `;`.
    private(set) var item: [Int]

    /// Whether the token is the keyword of a declaration that begins there, or begins a `static if` of declarations.
    private(set) var beginsDeclarations: [Bool]

    /// Whether a `}` ends the block that the token is in before any declaration begins.
    private(set) var endsBeforeDeclaration: [Bool]

    /// Looks through `tokens`, which end with the end-of-file marker. `closers` holds what closes each opening bracket.
    init(_ tokens: borrowing Span<Token>, closers: borrowing Span<Int?>) {
        openingOrEnd = Array(tokens.indices)
        item = openingOrEnd
        beginsDeclarations = Array(repeating: false, count: tokens.count)
        endsBeforeDeclaration = beginsDeclarations

        // Go backwards, so the answers for the tokens after each one are already known.
        for index in tokens.indices.dropLast().reversed() {
            // Find where the line goes, and which declaration the token begins.
            let token = tokens[index]
            if !token.endsStatement, !token.isPunct(.lbrace) {
                openingOrEnd[index] = openingOrEnd[index + 1]
            } else if token.kind == .newline || token.isPunct(.semicolon) {
                item[index] = item[index + 1]
            }
            let branch = item[min(openingOrEnd[index] + 1, tokens.count - 1)]
            beginsDeclarations[index] = tokens.beginsStaticIfOfDeclarations(at: index, holding: branch)
                || tokens.beginsDeclaration(at: index)

            // Pass over a bracket that is closed with all it holds.
            if let closer = closers[index] {
                endsBeforeDeclaration[index] = endsBeforeDeclaration[closer + 1]
            } else {
                endsBeforeDeclaration[index] = token.isPunct(.rbrace)
                    || !beginsDeclarations[index] && endsBeforeDeclaration[index + 1]
            }
        }
    }
}
