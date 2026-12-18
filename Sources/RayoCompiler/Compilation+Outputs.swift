import RayoCheckedProgram
import RayoIR
import RayoLLVM
import RayoSema

extension Compilation where Value == ParsedProgram {
    /// Ownership checks need IR, so checking also produces the IR used by later stages.
    consuming func validate(for target: consuming Target = .host) -> Compilation<IRProgram> {
        check(for: consume target)
            .then(Compiler.lowerAndCheckOwnership)
    }

    /// Ownership errors block the dump even though it shows the program before lowering.
    consuming func checkedDump() -> Compilation<CheckedProgram> {
        check()
            .validating(with: Compiler.lowerAndCheckOwnership)
    }

    consuming func irDump() -> Compilation<IRDump> {
        validate()
            .then { ir, _ in IRDump(program: copy ir) }
    }

    consuming func objectFile(at path: consuming String, build: consuming Build) -> Compilation<ObjectFile> {
        check(requiringMain: true)
            .then(Compiler.lowerAndCheckOwnership)
            .then { ir, _ in IRExecutable(ir) }
            .then { executable, _ in ObjectFile(executable: copy executable, path: copy path, build: copy build) }
    }
}
