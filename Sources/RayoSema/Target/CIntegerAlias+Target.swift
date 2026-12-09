import RayoCheckedProgram

extension CIntegerAlias {
    /// The type the alias names on `target`, which errors call by the alias.
    func type(on target: Target) -> ScalarType {
        namedType(on: target).aliased(as: self)
    }

    /// The fixed-width integer type of the alias's C type on `target`.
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
        case .cLongLong: .int64
        case .cULongLong: .uint64
        }
    }
}
