import RayoDiagnostics
import RayoLLVM
import RayoOwnership
import RayoSource

extension Compilation where Value == OwnershipCheckedModule {
    /// Generate the module's object bytes, and report a backend failure after the earlier stages' diagnostics.
    consuming func objectCode(
        build: borrowing Build,
        paths: borrowing SourcePaths,
        using emitter: borrowing (some ObjectCodeEmitter).Type,
    ) -> Compilation<[UInt8]> {
        then { [build = copy build, emitter = copy emitter] program, diagnostics in
            do {
                return try emitter.objectCode(for: program, sourcePaths: paths, build: build)
            } catch {
                diagnostics.append(Diagnostic(.emissionFailed(reason: String(describing: error))))
                return nil
            }
        }
    }
}
