/// One of the names a program gives C's standard integer types by, such as `CInt` for `int`, each of which names the
/// fixed-width integer type of its C type's size and signedness on the target.
package enum CIntegerAlias: String, CaseIterable, Sendable {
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
}
