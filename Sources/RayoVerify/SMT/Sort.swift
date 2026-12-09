/// The sort of an SMT term: a truth value, or a vector of bits of a fixed width, which holds an integer.
enum Sort: Hashable, Sendable {
    case bool
    case bitVector(width: Int)

    /// The sort as SMT-LIB writes it, such as `(_ BitVec 64)`.
    var text: String {
        switch self {
        case .bool: "Bool"
        case .bitVector(let width): "(_ BitVec \(width))"
        }
    }

    /// The width of a bit-vector sort. A Bool is never asked its width.
    var width: Int {
        guard case .bitVector(let width) = self else { preconditionFailure("a Bool has no width") }
        return width
    }
}
