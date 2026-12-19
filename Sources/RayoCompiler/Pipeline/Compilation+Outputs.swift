import RayoCheckedModule
import RayoIR
import RayoLLVM
import RayoSema
import RayoSource

extension Compilation where Value == ParsedModule {
    /// Ownership checks need IR, so checking also produces the IR used by later stages.
    consuming func validate(
        for target: consuming Target = .host,
        as kind: ProductKind? = nil,
    ) -> Compilation<IRModule> {
        check(for: consume target, as: kind)
            .then(Compiler.lowerAndCheckOwnership)
    }

    /// Check ownership and keep the typed module for the checked dump.
    consuming func checkedDump(as kind: ProductKind? = nil) -> Compilation<CheckedModule> {
        check(as: kind)
            .complete(after: Compiler.lowerAndCheckOwnership)
    }

    consuming func irDump(as kind: ProductKind? = nil) -> Compilation<IRDump> {
        validate(as: kind)
            .then { ir, _ in IRDump(module: copy ir) }
    }

    consuming func objectFile(
        at path: consuming String,
        build: consuming Build,
        as kind: ProductKind,
        paths: SourcePaths,
        using emitter: (some ObjectCodeEmitter).Type = LLVMEmitter.self,
    ) -> Compilation<ObjectFile> {
        validate(as: kind)
            .product(as: kind)
            .objectCode(build: build, paths: paths, using: emitter)
            .then { bytes, _ in ObjectFile(bytes: bytes, path: copy path) }
    }
}
