public import RayoSource

/// A source file and its tokens in order, ending with the end-of-file marker.
public struct TokenizedFile: Sendable {
    public let source: SourceFile
    public let tokens: [Token]

    /// Returns the tokens wholly inside the location, excluding the end-of-file marker.
    package func tokens(in location: borrowing SourceLocation) -> ArraySlice<Token> {
        let file = location.file
        precondition(file == source.id, "The location must belong to this file")
        let start = firstToken(atOrAfter: location.start.offset)
        var end = firstToken(atOrAfter: location.end.offset)

        // The selection can end partway through a token.
        if end > start, tokens[end - 1].location.end.offset > location.end.offset {
            end -= 1
        }
        return tokens[start..<end]
    }

    /// Finds the first token whose starting byte is at or past the offset.
    private func firstToken(atOrAfter offset: borrowing Int) -> Int {
        var lower = tokens.startIndex
        var upper = tokens.endIndex - 1

        // The final token is always the end-of-file marker.
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if tokens[middle].location.start.offset < offset {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }
}
