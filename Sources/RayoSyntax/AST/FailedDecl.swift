/// The parts of a declaration the parser recovered after a syntax error.
public struct FailedDecl: Sendable {
    /// The name, if the parser could read it.
    public let identifier: Identifier?
    public var name: String? { identifier?.text }
    public var parts: FailedDeclParts

    /// Whether the parser recognized a type declaration before the syntax error.
    var declaresType: Bool {
        switch parts {
        case .function:
            false
        case .structure:
            true
        }
    }
}

/// The parts of an invalid declaration that the parser could still identify.
public enum FailedDeclParts: Sendable {
    case function(
        parameters: [HeaderItem<Param>],
        result: TypeExpr?,
        implementation: FunctionImplementation<Block?, Identifier?>
    )
    case structure(fields: [HeaderItem<FieldDecl>], members: [Declaration])
}

/// A parameter or field in a declaration header.
public enum HeaderItem<Item: Sendable>: Sendable {
    case parsed(Item)
    /// Marks the position of a parameter or field the parser couldn't read.
    case failed
}
