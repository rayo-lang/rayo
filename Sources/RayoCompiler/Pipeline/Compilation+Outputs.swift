import RayoCheckedModule
import RayoLLVM
import RayoOwnership
import RayoSema
import RayoSource

extension Compilation where Value == ParsedModule {
    /// Ownership checks need IR, so checking also produces the IR used by later stages.
    consuming func validate(
        for target: consuming Target = .host,
        as kind: borrowing ProductKind? = nil,
    ) -> Compilation<OwnershipCheckedModule> {
        check(for: consume target, as: kind)
            .then(Compiler.lowerAndCheckOwnership)
    }

    /// Check ownership and keep the typed functions the product can call for the checked dump.
    consuming func checkedDump(as kind: borrowing ProductKind? = nil) -> Compilation<CheckedModule> {
        check(as: kind)
            .complete(after: Compiler.lowerAndCheckOwnership)
            .then { module, _ in module.withoutUnreachedFunctions() }
    }

    consuming func irDump(as kind: borrowing ProductKind? = nil) -> Compilation<IRDump> {
        validate(as: kind)
            .then { program, _ in IRDump(module: program.ir) }
    }

    consuming func objectFile(
        at path: consuming String,
        build: borrowing Build,
        as kind: borrowing ProductKind,
        paths: borrowing SourcePaths,
        using emitter: borrowing (some ObjectCodeEmitter).Type = LLVMEmitter.self,
    ) -> Compilation<ObjectFile> {
        validate(as: copy kind)
            .objectCode(build: build, paths: paths, using: emitter)
            .then { bytes, _ in ObjectFile(bytes: bytes, path: copy path) }
    }
}
