/// Where the lists in a file close: for each token, the `)` that closes the list the token is in.
enum ClosingParentheses {
    /// Gives, at each token's index, the index of the first `)` outside every bracket opened from that token on, or
    /// nil where the declaration ends first. The tokens end with the end-of-file marker.
    static func indices(_ tokens: borrowing Span<Token>) -> [Int?] {
        // Go backwards, so the answer for the tokens after each one is already known.
        var closing = [Int?](repeating: nil, count: tokens.count)
        var unmatchedClosers: [Int] = []
        for index in tokens.indices.reversed() {
            let token = tokens[index]
            switch token.kind {
            // An opening bracket is passed over with all it holds, up to the nearest closer without an opener yet.
            case .punct(.lparen),
                .punct(.lbrace),
                .punct(.lbracket):
                if let closer = unmatchedClosers.popLast() {
                    closing[index] = closing[closer + 1]
                }

            // A `)` closes the list itself.
            case .punct(.rparen):
                closing[index] = index
                unmatchedClosers.append(index)

            // A `}` ends the declaration, so no `)` closes the list.
            case .punct(.rbrace):
                unmatchedClosers.append(index)

            // A stray `]` is passed over.
            case .punct(.rbracket):
                closing[index] = closing[index + 1]
                unmatchedClosers.append(index)

            // Every other token is passed over, unless the declaration ends there.
            default:
                if !token.endsStatement {
                    closing[index] = closing[index + 1]
                }
            }
        }
        return closing
    }
}
