import RayoCheckedModule
import RayoDiagnostics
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
            errors += checked.module.refusedDeinits
            return checked.module.withoutUnreachedDependencies()
        }
    }
}

private extension CheckedModule {
    /// An error at each `deinit` whose body checked, since the stages after checking never run one: a program that
    /// declares it would compile and skip its code.
    var refusedDeinits: [Diagnostic] {
        functions.ids.compactMap { id in
            // The body's `self` lies where the source writes `deinit`.
            guard let receiver = bodies[id]?.locals.first, receiver.kind == .deinitSelf else {
                return nil
            }
            return Diagnostic(.unsupportedMember, at: receiver.range)
        }
    }
}
