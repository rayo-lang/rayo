import RayoCheckedProgram

/// A method of a pointer, which the compiler gives, and which takes the pointer before the call's arguments.
enum PointerMethod: CaseIterable {
    /// `advanced(by:)`, the pointer a number of pointee values further on.
    case advanced
    /// `distance(to:)`, how many pointee values lie from the pointer to another.
    case distance
    /// `cast(to:)`, the pointer's address as a pointer to a value of another type.
    case cast

    /// The method of a pointer called `name`, or nil where a pointer has none.
    init?(named name: String) {
        guard let method = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = method
    }

    /// The name a call writes to reach the method.
    var name: String {
        switch self {
        case .advanced: Builtin.advancedName
        case .distance: Builtin.distanceName
        case .cast: Builtin.castName
        }
    }

    /// The method as an error names it, with its labels, such as `advanced(by:)`.
    var operation: String {
        switch self {
        case .advanced: "\(name)(by:)"
        case .distance, .cast: "\(name)(to:)"
        }
    }

    /// Whether only `unsafe` code calls the method. The compiler can't check that a pointer it moves still points into
    /// the memory it was taken from, though a distance or a cast only reads addresses.
    var needsUnsafe: Bool {
        switch self {
        case .advanced: true
        case .distance, .cast: false
        }
    }

    /// The built-in the method calls on a pointer to a value of `pointee`, or nil for a cast, whose built-in also
    /// needs the type its argument names.
    func builtin(pointingTo pointee: RayoType) -> Builtin? {
        switch self {
        case .advanced: .advanced(of: pointee)
        case .distance: .distance(of: pointee)
        case .cast: nil
        }
    }
}
