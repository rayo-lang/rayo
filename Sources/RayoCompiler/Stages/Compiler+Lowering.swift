import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoOwnership

extension Compiler {
    /// Check every body that earlier stages left, and hand on the module only if no stage has reported an error.
    static func lowerAndCheckOwnership(
        _ checked: borrowing CheckedModule,
        errors: inout [Diagnostic],
    ) -> OwnershipCheckedModule? {
        // Make the module's control flow explicit for ownership checking.
        let ir = Lowering.lower(checked)

        // End each access at its last use and collect errors from every function.
        do {
            let owned = try OwnershipChecker.check(ir)

            // A recoverable error of an earlier stage can leave functions without their bodies.
            return errors.contains { $0.severity == .error } ? nil : owned
        } catch {
            errors += error.diagnostics
            return nil
        }
    }
}
