import RayoCheckedModule
import RayoSource

/// What a property of a value gives.
enum InstanceProperty {
    /// A field, or a pointer's `pointee`: the place that holds the property's value.
    case place(TypedPlace)
    /// A property that the value computes, such as an array's count.
    case computed(CheckedExpr)

    /// The property as a value that the source writes at `range`. A place waits for its position.
    func value(in range: borrowing SourceLocation) -> CheckedValue {
        switch self {
        case .place(let place):
            .waiting(.barePlace(BarePlace(place: place.place, placeType: place.type, range: copy range)))
        case .computed(let value):
            .typed(value)
        }
    }
}
