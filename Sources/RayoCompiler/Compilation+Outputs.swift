import RayoCheckedModule
import RayoIR
import RayoLLVM
import RayoSema
import RayoSource

extension Compilation where Value == ParsedModule {
    /// Ownership checks need IR, so checking also produces the IR used by later stages.
    consuming func validate(for target: consuming Target = .host, as kind: ProductKind? = nil) -> Compilation<IRModule> {
        check(for: consume target, as: kind)
            .then(Compiler.lowerAndCheckOwnership)
    }

    /// Ownership errors block the dump even though it shows the program before lowering.
    consuming func checkedDump(as kind: ProductKind? = nil) -> Compilation<CheckedModule> {
        check(as: kind)
            .validating(with: Compiler.lowerAndCheckOwnership)
    }

    consuming func irDump(as kind: ProductKind? = nil) -> Compilation<IRDump> {
        validate(as: kind)
            .then { ir, _ in IRDump(program: copy ir) }
    }

    consuming func objectFile(
        at path: consuming String,
        build: consuming Build,
        as kind: ProductKind,
        paths: SourcePaths,
        using emitter: (some ObjectCodeEmitter).Type = LLVMEmitter.self,
    ) -> Compilation<ObjectFile> {
        validate(as: kind)
            .then { ir, _ -> BuildProduct? in
                switch kind {
                case .executable: IRExecutable(ir).map(BuildProduct.executable)
                case .library: .library(ir)
                }
            }
            .objectCode(build: build, paths: paths, using: emitter)
            .then { bytes, _ in ObjectFile(bytes: bytes, path: copy path) }
    }
}
