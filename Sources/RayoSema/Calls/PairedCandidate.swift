import RayoCheckedModule

/// A function that a call may reach, with each of the call's arguments beside the parameter that takes it. Every rule
/// that tells the candidates of a call apart reads these pairs.
struct PairedCandidate {
    /// An argument of the call, and the parameter of the function that takes it.
    typealias Pair = (parameter: Parameter, value: CheckedValue)

    let signature: Signature
    /// The pairs, in the order the call passes the arguments.
    let pairs: [Pair]

    /// Pairs the arguments whose labels are `labels` and whose values are `values` with the parameters of `signature`,
    /// or gives nil where the function takes no arguments with these labels, in this order.
    init?(_ signature: consuming Signature, passing labels: borrowing [String?], _ values: consuming [CheckedValue]) {
        guard let pairs = signature.pairing(values), pairs.map(\.parameter.label) == copy labels else {
            return nil
        }
        self.pairs = pairs.map { (parameter: $0.parameter, value: $0.argument) }
        self.signature = signature
    }

    /// Whether a borrowing parameter takes each argument written as a `&`, or with a branch written so.
    var takesReferences: Bool {
        pairs.allSatisfy { $0.parameter.convention == .borrowed || !$0.value.mayLendPlace }
    }

    /// Whether each argument written as a `mutable` goes to a parameter that borrows its argument for change, and
    /// each other argument to one that doesn't.
    var takesMutableLends: Bool {
        pairs.allSatisfy { ($0.parameter.convention == .mutable) == $0.value.lendsForChange }
    }

    /// Whether each argument that waits for a type goes to a parameter of the type it settles to where its position
    /// gives none, as a number's goes to an `Int`. A typed argument goes to any parameter.
    var givesDefaultTypes: Bool {
        pairs.allSatisfy { parameter, value in
            // A typed argument picks by its own type, and one with no default type, such as `.init(…)`, picks none.
            guard value.type == nil, let defaultType = value.typeOrDefault else {
                return value.type != nil
            }
            return defaultType == parameter.type
        }
    }

    /// Whether each argument goes to a parameter that takes it with no conversion: a reference, as `areReferences`
    /// counts it, to a borrowing one and any other value to an owning one, each typed value of the parameter's own
    /// type. A parameter whose type isn't known takes any type.
    func takesUnconverted(areReferences: borrowing [Bool]) -> Bool {
        // Compare how each parameter takes its argument with what the argument counts as.
        let areBorrowed = pairs.map { $0.parameter.convention == .borrowed }
        guard areBorrowed == copy areReferences else {
            return false
        }

        // Compare the types that are known.
        return pairs.allSatisfy { parameter, value in
            guard let type = value.type, let parameterType = parameter.type else {
                return true
            }
            return type == parameterType
        }
    }

    /// Whether each argument the filter picks fits its parameter's type, where `declarations` gives the members an
    /// implicit member names. A parameter whose type isn't known takes any argument, so a mistake in the declaration
    /// gives no further error at each call.
    func fitsTypes(
        in declarations: borrowing Declarations,
        where isConsidered: borrowing (CheckedValue) -> Bool = { _ in true },
    ) -> Bool {
        for (parameter, value) in pairs where isConsidered(value) {
            if let type = parameter.type, !fits(value, type, in: declarations) {
                return false
            }
        }
        return true
    }

    /// Whether one of the arguments names a member of its parameter's type whose declaration failed, so nothing says
    /// whether the function takes it.
    func passesFailedMember(in declarations: borrowing Declarations) -> Bool {
        for (parameter, value) in pairs {
            if let type = parameter.type, value.namesFailedMember(in: type, among: declarations) {
                return true
            }
        }
        return false
    }

    /// Whether `value` fits a parameter of `type`, where `declarations` gives the members an implicit member names.
    private func fits(
        _ value: borrowing CheckedValue,
        _ type: borrowing RayoType,
        in declarations: borrowing Declarations,
    ) -> Bool {
        // The prelude's built-ins of one name stand in for one generic function, which binds an argument that waits
        // for a type to its default type, whatever its value. So only that type's built-in takes it, and `UInt8(1)`
        // converts an Int.
        if signature.isBuiltin, value.type == nil, let defaultType = value.typeOrDefault {
            return TypeFit.fits(defaultType, type)
        }
        return value.fits(type, in: declarations)
    }
}
