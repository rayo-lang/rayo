import LLVM
import RayoCheckedProgram

/// Which integer and Bool arguments the target's C calling convention has a caller extend to a wider register, and
/// whether it extends each by its sign or with zeros, as clang lowers C's calls for the target.
struct CArgumentExtension: Equatable {
    /// How a convention has a caller pass a 32-bit integer that is narrower than the processor's registers.
    enum WordExtension: Equatable {
        /// As it is, with the register's upper bits left undefined.
        case none
        /// Extended by its sign where it is signed, and with zeros where it is not.
        case bySignedness
        /// Extended by its sign, signed or not.
        case bySign
    }

    /// The width of C's `int`. The caller extends an integer or a Bool narrower than it, as C promotes it.
    let intWidth: Int
    /// How the caller passes a 32-bit integer that C doesn't promote.
    let wordExtension: WordExtension

    /// The extension of the C calling convention of the target that `triple` names.
    init(triple: String) {
        // The triple's first part names the processor, which decides the convention.
        let architecture = triple.prefix { $0 != "-" }
        switch architecture {
        // These 16-bit processors' C has an `int` of 16 bits.
        case "avr", "msp430":
            intWidth = 16
            wordExtension = .none
        // On these 64-bit processors, a register holds a 32-bit value extended by its sign, whatever its type, so
        // that 32-bit and 64-bit comparisons agree.
        case "riscv64", "mips64", "mips64el", "mipsisa64r6", "mipsisa64r6el", "loongarch64":
            intWidth = 32
            wordExtension = .bySign
        // These 64-bit processors' conventions fill a register with every integer argument, as its type says.
        case "powerpc64", "powerpc64le", "ppc64", "ppc64le", "s390x", "systemz", "sparcv9", "sparc64":
            intWidth = 32
            wordExtension = .bySignedness
        // Every other processor's C promotes only what is narrower than its 32-bit `int`, and passes a 32-bit integer
        // as it is. A processor whose C extends more needs a case above.
        default:
            intWidth = 32
            wordExtension = .none
        }
    }

    /// The attribute that extends an argument of `type`, an integer or a Bool, or nil where the caller passes it as
    /// it is.
    func attribute(extending type: ScalarType) -> Attribute? {
        switch type.kind {
        // A Bool is C's `bool`, which C promotes to `int` with zeros.
        case .bool: .zeroExtend
        case .integer(let width, let isSigned) where width < intWidth: isSigned ? .signExtend : .zeroExtend
        case .integer(32, let isSigned): wordAttribute(isSigned: isSigned)
        case .integer: nil
        }
    }

    /// The attribute that extends a 32-bit argument, signed where `isSigned` says, that C doesn't promote.
    private func wordAttribute(isSigned: Bool) -> Attribute? {
        switch wordExtension {
        case .none: nil
        case .bySignedness: isSigned ? .signExtend : .zeroExtend
        case .bySign: .signExtend
        }
    }
}
