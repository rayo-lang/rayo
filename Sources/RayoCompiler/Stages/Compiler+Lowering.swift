import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoOwnership

extension Compiler {
    /// Check every body that earlier stages left. Hand on the functions the product can call, or nothing if any stage
    /// has reported an error.
    static func lowerAndCheckOwnership(
        _ checked: borrowing CheckedModule,
        errors: inout [Diagnostic],
    ) -> OwnershipCheckedModule? {
        // Make the module's control flow explicit for ownership checking.
        let ir = Lowering.lower(checked)

        // End each access at its last use and collect errors from every function.
        do {
            var owned = try OwnershipChecker.check(ir)

            // A recoverable error of an earlier stage can leave functions without their bodies.
            guard !errors.contains(where: { $0.severity == .error }) else {
                return nil
            }

            // Drop the functions that only the checks needed.
            owned.keep(only: checked.reachedFunctions)
            return owned
        } catch {
            errors += error.diagnostics
            return nil
        }
    }
}
