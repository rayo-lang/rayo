/// What a module is built as, which says how code outside the module enters it.
public enum Product: Equatable, Sendable {
    /// The runtime calls `main`, where the program starts.
    case executable(main: FunctionID)
    /// Other modules call the library's functions. One of them named `main` has no special role.
    case library

    /// The function an executable starts at. A library has none.
    public var main: FunctionID? {
        switch self {
        case .executable(let main):
            main
        case .library:
            nil
        }
    }
}
