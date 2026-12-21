import LLVM
import RayoCheckedModule

/// How LLVM holds the values of a scalar type: as integers of the type's width, whose bits its operations read as
/// signed or not. A Bool is a one-bit integer, which reads as unsigned.
struct NumberFormat: Equatable {
    /// The LLVM type that holds a value.
    let type: AnyIntegerType
    let signedness: Signedness

    /// The format of `scalar`'s values, whose LLVM type `maker` makes.
    init(of scalar: borrowing ScalarType, with maker: borrowing TypeMaker) {
        type = maker.integerType(bitWidth: scalar.bitWidth)
        signedness = scalar.isSigned ? .signed : .unsigned
    }

    /// The constant that holds `value`, which the format's type holds.
    func constant(_ value: borrowing Int128) -> AnyIntValue {
        type.constant(value)
    }

    /// `value`, which must be a value of this format, as LLVM holds one.
    func value(_ value: consuming AnyValue) -> AnyIntValue {
        // Checking gives an operation only values of the type it works in.
        guard let integer = AnyIntValue(value), integer.bitWidth == type.bitWidth else {
            preconditionFailure("a value of this format is held as an i\(type.bitWidth)")
        }
        return integer
    }
}
