import RayoCheckedModule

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

    /// The extension of the C calling convention of the target LLVM names `targetName`, as
    /// `TargetMachine.targetName` gives it.
    init(targetName: borrowing String) {
        switch targetName {
        // These 16-bit processors' C has an `int` of 16 bits.
        case "avr",
            "msp430":
            intWidth = 16
            wordExtension = .none
        // On these 64-bit processors, a register holds a 32-bit value extended by its sign, whatever its type, so
        // that 32-bit and 64-bit comparisons agree.
        case "riscv64",
            "riscv64be",
            "mips64",
            "mips64el",
            "loongarch64":
            intWidth = 32
            wordExtension = .bySign
        // These 64-bit processors' conventions fill a register with every integer argument, as its type says.
        case "ppc64",
            "ppc64le",
            "systemz",
            "sparcv9":
            intWidth = 32
            wordExtension = .bySignedness
        // Every other target's C promotes only what is narrower than its 32-bit `int`, and passes a 32-bit integer
        // as it is. A target whose C extends more needs a case above.
        default:
            intWidth = 32
            wordExtension = .none
        }
    }

    /// How the caller extends an argument of `type`, an integer or a Bool, or nil where it passes it as it is.
    func `extension`(of type: borrowing ScalarType) -> ParameterPassing.Extension? {
        switch type.kind {
        // A Bool is C's `bool`, which C promotes to `int` with zeros.
        case .bool:
            .withZeros
        case .integer(let width, let isSigned) where width < intWidth:
            isSigned ? .bySign : .withZeros
        case .integer(32, let isSigned):
            extensionOfWord(isSigned: isSigned)
        case .integer,
            .floatingPoint:
            nil
        }
    }

    /// How the caller extends a 32-bit argument, signed where `isSigned` says, that C doesn't promote.
    private func extensionOfWord(isSigned: consuming Bool) -> ParameterPassing.Extension? {
        switch wordExtension {
        case .none:
            nil
        case .bySignedness:
            isSigned ? .bySign : .withZeros
        case .bySign:
            .bySign
        }
    }
}
