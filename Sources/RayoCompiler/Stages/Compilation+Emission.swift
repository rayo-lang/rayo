import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoSema
import RayoSource

extension Compilation where Value == IRModule {
    /// Prepare a library or pair the module with its executable entry point.
    consuming func product(as kind: ProductKind) -> Compilation<BuildProduct> {
        then { ir, _ in
            switch kind {
            case .executable: IRExecutable(ir).map(BuildProduct.executable)
            case .library: .library(ir)
            }
        }
    }
}

extension Compilation where Value == BuildProduct {
    /// Generate object bytes only after the module passes all checks.
    consuming func objectCode(
        build: Build,
        paths: SourcePaths,
        using emitter: (some ObjectCodeEmitter).Type,
    ) -> Compilation<[UInt8]> {
        then { product, diagnostics in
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
