import RayoCheckedModule
import RayoSource

/// An input to an operation: a constant, or the value at a place, either read or moved out.
public enum Operand: Equatable, Sendable {
    case constant(Constant)
    /// Reads the value at the place, which keeps it. The range is where the source names the place. An operation that
    /// takes the value as its own reads only a value that it copies.
    case read(Place, at: SourceLocation)
    /// Moves the value out of the place, a local, a field of one or the place that a taken reference leads to, which
    /// then holds no value until it is assigned again. The range is where the source names the place. An operation that
    /// takes a temporary's value moves it out, so a temporary whose life ends holds a value only where nothing took it.
    case move(Place, at: SourceLocation)

    /// The place the operand reads or moves, or nil for a constant.
    public var place: Place? {
        switch self {
        case .read(let place, _),
            .move(let place, _):
            place
        case .constant:
            nil
        }
    }

    /// Lends `visit` each thing that finding the operand's value does, in turn: nothing for a constant, and otherwise
    /// the reads that finding its place makes, then the read or the move of the place.
    func forEachEffect(_ visit: borrowing (Effect) -> Void) {
        switch self {
        case .constant:
            break
        case .read(let place, let range):
            place.forEachFindingRead(at: range, visit)
            visit(.read(place, at: range))
        case .move(let place, let range):
            place.forEachFindingRead(at: range, visit)
            visit(.move(place, at: range))
        }
    }

    /// The type of the operand's value, in the given body of a program with the given structs.
    public func type(in body: borrowing IRBody, types: borrowing TypeTable) -> RayoType {
        switch self {
        case .constant(let constant):
            constant.type
        case .read(let place, _),
            .move(let place, _):
            place.type(in: body, types: types)
        }
    }
}

/// A value written into the IR itself, an integer, a float or a Boolean, as a literal in the source gives it.
public enum Constant: Equatable, Sendable {
    /// An integer, and the integer type that holds it.
    case integer(Int128, ScalarType)
    /// A float, which the floating-point type that holds it represents exactly.
    case float(Double, ScalarType)
    case bool(Bool)

    public var type: RayoType {
        switch self {
        case .integer(_, let type),
            .float(_, let type):
            .scalar(type)
        case .bool:
            .bool
        }
    }
}
