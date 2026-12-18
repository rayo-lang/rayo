import RayoCheckedModule

/// A checked IR module and the way its callers enter it.
public enum BuildProduct: Sendable {
    /// The runtime invokes the module's entry point.
    case executable(IRExecutable)
    /// Other modules call the library's exported functions directly.
    case library(IRModule)

    public var module: IRModule {
        switch self {
        case .executable(let executable): executable.module
        case .library(let module): module
        }
    }

    /// Only an executable supplies the function called by the runtime.
    public var main: FunctionID? {
        switch self {
        case .executable(let executable): executable.main
        case .library: nil
        }
    }
}
