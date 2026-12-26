import RayoCheckedModule
import RayoSema
import RayoSource
import RayoStd
import RayoSyntax

extension Compilation where Value == ParsedModule {
    consuming func check(
        for target: consuming Target = .host,
        as kind: borrowing ProductKind? = nil,
        prelude: consuming [UInt8] = Std.prelude,
    ) -> Compilation<CheckedModule> {
        then { [kind = copy kind, prelude = consume prelude] module, errors in
            // The standard library has its own scope and the next file ID after the module's inputs.
            let id = SourceFileID(index: module.files.count)
            let source = SourceFile(id: consume id, bytes: copy prelude)
            let (file, diagnostics) = source.parse()
            errors += diagnostics
            guard let file else {
                return nil
            }

            // Resolve declarations across all input files before dropping what they don't reach of the prelude.
            let standard = ParsedModule([file], named: .std)
            let checked = Checker.check(module, seeing: standard, for: target, as: kind)
            errors += checked.diagnostics
            return checked.module.withoutUnreachedDependencies()
        }
    }
}
