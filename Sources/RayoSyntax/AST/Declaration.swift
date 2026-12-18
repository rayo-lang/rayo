public import RayoSource

/// A function or type declaration at file scope or in a type's body, including one that failed to parse.
public enum Declaration: Sendable {
    case function(FuncDecl)
    case externFunction(ExternFuncDecl)
    case structure(StructDecl)
    case enumeration(EnumDecl)
    case failed(FailedDecl)

    /// Declarations in the body of a type, in source order.
    public var members: [Declaration] {
        switch self {
        case .structure(let type): type.members
        case .enumeration(let type): type.members
        case .function, .externFunction, .failed: []
        }
    }

    /// The name the declaration declares, or nil where it failed before its name.
    public var name: String? {
        switch self {
        case .function(let function): function.name
        case .externFunction(let function): function.name
        case .structure(let structure): structure.name
        case .enumeration(let type): type.name
        case .failed(let failed): failed.name
        }
    }

    /// Where the name is written, or nil where the declaration failed before its name.
    public var nameRange: SourceRange? {
        switch self {
        case .function(let function): function.nameRange
        case .externFunction(let function): function.nameRange
        case .structure(let structure): structure.nameRange
        case .enumeration(let type): type.nameRange
        case .failed(let failed): failed.nameRange
        }
    }

    /// Whether the declaration declares a type rather than a function, which its keyword tells even where it failed.
    public var declaresType: Bool {
        switch self {
        case .function, .externFunction: false
        case .structure, .enumeration: true
        case .failed(let failed):
            switch failed.parts {
            case .function, .externFunction: false
            case .structure: true
            }
        }
    }
}
