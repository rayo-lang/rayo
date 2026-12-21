import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoOwnership

extension Compiler {
    static func lowerAndCheckOwnership(
        _ checked: borrowing CheckedModule,
        errors: inout [Diagnostic],
    ) -> IRModule {
        // Make the module's control flow explicit for ownership checking.
        let ir = Lowering.lower(checked)

        // End each access at its last use and collect errors from every function.
        let (owned, found) = OwnershipChecker.check(ir)
        errors += found.values.joined()
        return consume owned
    }
}
