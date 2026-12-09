/// An S-expression of what a solver prints: an atom, such as `sat` or `#x0005`, or a list of them.
indirect enum SExpression: Equatable, Sendable {
    case atom(String)
    case list([SExpression])

    /// The S-expressions of `text`, in order. A quoted string is one atom, quotes and all.
    static func parse(_ text: String) -> [SExpression] {
        var stack: [[SExpression]] = [[]]
        var atom = ""
        var quoted = false

        // An atom ends at a space, a newline or a parenthesis, unless it is a quoted string, which ends at its quote.
        for character in text {
            if quoted {
                atom.append(character)
                if character == "\"" { quoted = false }
                continue
            }
            switch character {
            case "\"":
                atom.append(character)
                quoted = true
            case "(", ")", " ", "\n", "\t", "\r":
                if !atom.isEmpty { stack[stack.count - 1].append(.atom(atom)) }
                atom = ""
                if character == "(" { stack.append([]) }
                if character == ")", stack.count > 1 {
                    let list = stack.removeLast()
                    stack[stack.count - 1].append(.list(list))
                }
            default:
                atom.append(character)
            }
        }
        if !atom.isEmpty { stack[stack.count - 1].append(.atom(atom)) }
        return stack[0]
    }
}
