import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoSema
import RayoSource

extension Compilation where Value == IRModule {
    /// Select how the runtime and other modules can call this module.
    consuming func product(as kind: borrowing ProductKind) -> Compilation<BuildProduct> {
        then { [kind = copy kind] ir, _ in
            switch kind {
            case .executable:
                .executable(ir)
            case .library:
                .library(ir)
            }
        }
    }
}

extension Compilation where Value == BuildProduct {
    /// Generate object bytes only after the module passes all checks.
    consuming func objectCode(
        build: borrowing Build,
        paths: borrowing SourcePaths,
        using emitter: borrowing (some ObjectCodeEmitter).Type,
    ) -> Compilation<[UInt8]> {
        then { [build = copy build, emitter = copy emitter] product, diagnostics in
            // Recoverable errors can leave a partial module for checking.
            guard !diagnostics.contains(where: { $0.severity == .error }) else {
                return nil
            }

            // Keep backend failures alongside the diagnostics from earlier stages.
            do {
                return try emitter.objectCode(for: product, sourcePaths: paths, build: build)
            } catch {
                diagnostics.append(Diagnostic(.emissionFailed(reason: String(describing: error))))
                return nil
            }
        }
    }
}
