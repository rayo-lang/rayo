/// The value that an integer literal's digits write, however many there are.
public enum IntegerMagnitude: Sendable, Hashable, CustomStringConvertible {
    /// A value that 64 bits hold.
    case narrow(UInt64)
    /// A larger value, as digits without `_`: decimal ones, or hexadecimal ones after a `0x`.
    case wide(digits: String)

    /// The digits that write the value, as `wide` holds them.
    public var description: String {
        switch self {
        case .narrow(let value):
            String(value)
        case .wide(let digits):
            digits
        }
    }
}
