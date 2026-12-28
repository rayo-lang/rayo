/// Where the lists in a file close: for each token, the `)` that closes the list the token is in.
enum ClosingParentheses {
    /// Gives, at each token's index, the index of the first `)` outside every bracket opened from that token on, or
    /// nil where the declaration ends first. `closers` holds what closes each opening bracket, and the tokens end with
    /// the end-of-file marker.
    static func indices(_ tokens: borrowing Span<Token>, closers: borrowing Span<Int?>) -> [Int?] {
        // Go backwards, so the answer for the tokens after each one is already known.
        var closing = [Int?](repeating: nil, count: tokens.count)
        for index in tokens.indices.reversed() {
            let token = tokens[index]
            if let closer = closers[index] {
                // A bracket that is closed is passed over with all it holds.
                closing[index] = closing[closer + 1]
            } else if token.isPunct(.rparen) {
                // A `)` closes the list itself.
                closing[index] = index
            } else if !token.endsStatement, !token.isPunct(.lbrace) {
                // Every other token is passed over, unless the declaration ends there or goes on in a block that is
                // never closed.
                closing[index] = closing[index + 1]
            }
        }
        return closing
    }
}
