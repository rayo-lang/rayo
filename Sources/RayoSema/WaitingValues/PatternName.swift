import RayoSyntax

/// A name that a pattern writes, apart from the names of its cases.
struct PatternName {
    let identifier: Identifier
    /// Whether the name stands where a pattern binds one: bare, inside a case's payload.
    let isBound: Bool
}

extension Expr {
    /// The names that this expression writes as a pattern, or as a part of a payload, whether or not the pattern is
    /// valid.
    func patternNames(insidePayload: borrowing Bool = false) -> [PatternName] {
        switch unparenthesized.kind {
        case .name(.unqualified, let identifier):
            identifier.text == "_" ? [] : [PatternName(identifier: identifier, isBound: insidePayload)]
        // Only a case has a payload.
        case .call(let callee, let arguments) where callee.unparenthesized.unqualifiedName == nil:
            arguments.flatMap { $0.value.patternNames(insidePayload: true) }
        // Any other expression, such as a name with a mark, binds none of the names in it.
        default:
            children.flatMap { child -> [PatternName] in
                guard case .expression(let part) = child else {
                    return []
                }
                return part.patternNames()
            }
        }
    }
}
