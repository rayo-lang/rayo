import RayoCheckedModule

/// An IR module with a known entry point.
public struct IRExecutable: Equatable, Sendable {
    public let module: IRModule
    public let main: FunctionID

    /// Only modules with a designated entry point can start an executable.
    public init?(_ module: IRModule) {
        guard let main = module.main else {
            return nil
        }
        self.module = module
        self.main = main
    }
}
