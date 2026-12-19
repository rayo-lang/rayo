/// How `ptr(to:)` is lent the place whose address it gives: shared, as `ptr(to: x)` writes it, or for change, as
/// `ptr(to: mutable x)` does.
public enum AddressLend: Hashable, Sendable, CaseIterable {
    case shared
    case mutable

    /// The convention of the parameter that is lent the place so.
    public var convention: ParameterConvention {
        switch self {
        case .shared: .borrowed
        case .mutable: .mutable
        }
    }
}
