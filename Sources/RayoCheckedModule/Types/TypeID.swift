/// Identifies one of a program's named types by the kind of declaration that declares it, and carries the module that
/// declares it and the name it is declared by.
public enum TypeID: Hashable, Sendable {
    case structure(StructID)

    public var module: ModuleName {
        switch self {
        case .structure(let id):
            id.module
        }
    }

    public var name: String {
        switch self {
        case .structure(let id): id.name
        }
    }
}
