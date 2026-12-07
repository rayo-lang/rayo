import RayoCheckedProgram

/// One of the names a program gives C's integer types by, such as `CInt` for `int`, each of which names the
/// fixed-width integer type of its C type's size and signedness on the target.
enum CIntegerAlias: String, CaseIterable {
    case cChar = "CChar"
    case cSignedChar = "CSignedChar"
    case cUnsignedChar = "CUnsignedChar"
    case cShort = "CShort"
    case cUShort = "CUShort"
    case cInt = "CInt"
    case cUInt = "CUInt"
    case cLong = "CLong"
    case cULong = "CULong"
    case cLongLong = "CLongLong"
    case cULongLong = "CULongLong"
    case cSize = "CSize"
    case cPtrDiff = "CPtrDiff"
    case cIntPtr = "CIntPtr"
    case cUIntPtr = "CUIntPtr"

    /// The type the alias names on `target`, which errors call by the alias.
    func type(on target: Target) -> ScalarType {
        namedType(on: target).aliased(as: rawValue)
    }

    /// The fixed-width integer type of the alias's C type on `target`. Every target `rayoc` compiles for has 64-bit
    /// pointers, so the size types are 64 bits wide.
    private func namedType(on target: Target) -> ScalarType {
        switch self {
        case .cChar: target.hasSignedChar ? .int8 : .uint8
        case .cSignedChar: .int8
        case .cUnsignedChar: .uint8
        case .cShort: .int16
        case .cUShort: .uint16
        case .cInt: .int32
        case .cUInt: .uint32
        case .cLong: target.hasNarrowLong ? .int32 : .int64
        case .cULong: target.hasNarrowLong ? .uint32 : .uint64
        case .cLongLong, .cPtrDiff, .cIntPtr: .int64
        case .cULongLong, .cSize, .cUIntPtr: .uint64
        }
    }
}
