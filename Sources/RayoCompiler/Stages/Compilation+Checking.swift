import RayoCheckedModule
import RayoSema
import RayoSource
import RayoStd
import RayoSyntax

extension Compilation where Value == ParsedModule {
    consuming func check(
        for target: consuming Target = .host,
        as kind: ProductKind? = nil,
        prelude: [UInt8] = Std.prelude,
    ) -> Compilation<CheckedModule> {
        then { module, errors in
            // The standard library has its own scope and the next file ID after the module's inputs.
            let (file, diagnostics) = Parser.parse(prelude, in: SourceFileID(index: module.files.count))
            errors += diagnostics
            guard let file else {
                return nil
            }

            // Resolve declarations across all input files before selecting the functions to lower.
            let standard = ParsedModule([file], named: .std)
            let checked = Checker.check(module, seeing: standard, for: target, as: kind)
            errors += checked.diagnostics
            return checked.module.withoutUnreachedFunctions()
        }
    }
}
