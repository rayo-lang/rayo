import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoLLVM
import RayoOwnership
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

extension Compiler {
    static func sourcePaths(compiling paths: [String]) -> SourcePaths {
        let all = paths + [Std.preludePath]
        return SourcePaths(Dictionary(uniqueKeysWithValues: all.enumerated().map {
            (SourceFileID(index: $0.offset), $0.element)
        }))
    }

    static func parse(_ sources: consuming [[UInt8]], named name: ModuleName = .main) -> Compilation<ParsedModule> {
        // Assign file IDs in the same order as the paths used for diagnostics.
        var errors: [Diagnostic] = []
        var files: [SourceFile] = []
        for (index, bytes) in sources.enumerated() {
            let (file, diagnostics) = Parser.parse(bytes, in: SourceFileID(index: index))
            errors += diagnostics
            if let file {
                files.append(file)
            }
        }

        // Checking needs a syntax tree for every input file.
        guard files.count == sources.count else {
            return Compilation(value: nil, diagnostics: consume errors)
        }
        let module = ParsedModule(consume files, named: name)
        return Compilation(value: consume module, diagnostics: consume errors)
    }

    static func lowerAndCheckOwnership(
        _ checked: borrowing CheckedModule,
        errors: inout [Diagnostic],
    ) -> IRModule {
        // Make the program's control flow explicit for ownership checking.
        let ir = Lowering.lower(checked)

        // End each access at its last use and collect errors from every function.
        let (owned, found) = OwnershipChecker.check(ir)
        errors += found.values.joined()
        return consume owned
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
