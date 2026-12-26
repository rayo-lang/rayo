import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a call of a struct's primary initializer, whose arguments give each of the struct's fields once, labeled by
/// its name, in the order the struct declares them, and take their values owned.
struct InitializerChecker {
    /// The field an argument gives a value for.
    private enum GivenField {
        /// The field at this place in the struct's declaration, under its own label.
        case field(Int)
        /// The field at this place in the struct's declaration, under a label that isn't its own, which was reported.
        case mislabeled(Int)
        /// No field, which was reported.
        case noField

        /// The field's place in the struct's declaration, where the argument gives one.
        var field: Int? {
            switch self {
            case .field(let field),
                .mislabeled(let field):
                field
            case .noField:
                nil
            }
        }

        /// Whether the argument gives a field under the field's own label.
        var isLabeledRight: Bool {
            switch self {
            case .field:
                true
            case .mislabeled, .noField:
                false
            }
        }
    }

    let expressions: ExpressionChecker

    private var errors: ErrorList { expressions.module.errors }

    /// Checks a call that makes the struct `id`, which declares `fields`, such as `Enemy(hp: 100, armor: 5)`, and
    /// returns the checked call, or nil when it has a mistake, which is reported. Each argument is matched to the field
    /// it gives a value for, so that an error about it names the field. Every argument is checked, even when the call
    /// as a whole doesn't fit.
    func checkCall(
        making id: borrowing StructID,
        of fields: borrowing [Field],
        passing arguments: borrowing [CallArgument],
        in range: borrowing SourceLocation,
    ) -> CheckedExpr? {
        // Match each argument to its field, and check its value against the field's type.
        let given = fieldsGiven(by: arguments, among: fields, of: id)
        let values = values(of: arguments, givenTo: given, among: fields, of: id)
        let hasEveryField = reportLeftOut(of: fields, given: given, in: range)
        let isInOrder = reportOutOfOrder(given, by: arguments, among: fields)

        // A call that fails any of these was reported.
        guard let values, hasEveryField, isInOrder, given.allSatisfy(\.isLabeledRight) else {
            return nil
        }

        // Give the call of the struct's primary initializer.
        let initializer = expressions.module.declarations.primaryInitializer(of: id)
        let type = RayoType.named(.structure(copy id))
        let call = initializer.target.call(
            passing: values,
            to: initializer.parameters,
            returning: type,
            among: expressions.module.declarations.types,
        )
        return CheckedExpr(kind: call, type: type, range: copy range)
    }

    /// Finds the field each argument gives a value for. An argument whose label names a field gives that field, and
    /// one without such a label gives the field at its own place in the call. Reports an argument that gives no
    /// field, or a field an earlier argument gave already, and an argument whose label isn't its field's name.
    private func fieldsGiven(
        by arguments: borrowing [CallArgument],
        among fields: borrowing [Field],
        of id: borrowing StructID,
    ) -> [GivenField] {
        // Give each argument whose label names a field that field, unless an argument before it gave the field.
        var given: [GivenField?] = Array(repeating: nil, count: arguments.count)
        var taken: Set<Int> = []
        for (index, argument) in arguments.enumerated() {
            // An argument without a label, or with one that names no field, is matched below.
            guard let label = argument.label, let field = fields.firstIndex(where: { $0.name == label }) else {
                continue
            }

            // A field that an argument before gave is reported, and this argument gives none.
            guard taken.insert(field).inserted else {
                errors.report(.fieldGivenTwice(field: label), at: argument.location)
                given[index] = GivenField.noField
                continue
            }

            // The argument gives the field its label names.
            given[index] = .field(field)
        }

        // Give each other argument the field at its own place, where no label gave that field: its label, or its lack
        // of one, is the mistake.
        for (index, argument) in arguments.enumerated() where given[index] == nil {
            // An argument with no field left at its place gives none, which is reported.
            guard index < fields.count, taken.insert(index).inserted else {
                reportNoField(for: argument, of: id)
                given[index] = GivenField.noField
                continue
            }

            // Report the label, which isn't the field's.
            let expected = ArgumentLabel(fields[index].name)
            let found = ArgumentLabel(argument.label)
            errors.report(.argumentLabel(expected: expected, found: found), at: argument.location)
            given[index] = .mislabeled(index)
        }

        // Every argument has its field now, or none.
        return given.compactMap { $0 }
    }

    /// Reports an argument that gives none of the struct's fields, naming its label where it has one.
    private func reportNoField(for argument: borrowing CallArgument, of id: borrowing StructID) {
        // The error names the label, or says that there is none.
        let code: ErrorCode = switch argument.label {
        case let label?:
            .noSuchField(type: expressions.typeName(of: .named(.structure(copy id))), field: label)
        case nil:
            .argumentNamesNoField(type: expressions.typeName(of: .named(.structure(copy id))))
        }

        // Report it at the argument.
        errors.report(code, at: argument.location)
    }

    /// Checks each argument's value against the type of the field it gives, of the struct `id`; the struct takes the
    /// value as its own. Returns the checked values, or nil when any value has a mistake or gives no field.
    private func values(
        of arguments: borrowing [CallArgument],
        givenTo given: borrowing [GivenField],
        among fields: borrowing [Field],
        of id: borrowing StructID,
    ) -> [CheckedExpr]? {
        // The struct owns each value, whatever field takes it.
        let owner = ArgumentParameter(
            callee: id.name,
            convention: .owned,
            kind: .function,
            lentTemporary: .unsupported,
            isBorrowedByOverload: false,
        )

        // Check every argument, so each one's errors are reported, before any failure fails the call.
        var values: [CheckedExpr] = []
        for (argument, given) in zip(arguments, given) {
            // An argument that gives no field was reported, and its value settles on its own, for its own errors.
            guard let index = given.field else {
                expressions.reportSettlingErrors(of: [argument.value])
                continue
            }
            let field = fields[index]
            let mismatch = Expectation.Mismatch.unlessConvertible {
                .fieldTypeMismatch(field: field.name, expected: $0, found: $1)
            }
            let expected = Expectation(field.type, at: .argument(owner), mismatch: mismatch)

            // A value that failed, or that has another type than its field's, was reported.
            guard let value = argument.settled(expecting: expected, by: expressions) else {
                continue
            }
            values.append(value)
        }
        return values.count == arguments.count ? values : nil
    }

    /// Reports each field that no argument gives a value for, and returns whether every field has one.
    private func reportLeftOut(
        of fields: borrowing [Field],
        given: borrowing [GivenField],
        in range: borrowing SourceLocation,
    ) -> Bool {
        // Find the fields that no argument gives.
        let givenFields = Set(given.compactMap(\.field))
        let leftOut = fields.indices.filter { !givenFields.contains($0) }

        // Report each at the call, which has no argument to report it at.
        for field in leftOut {
            errors.report(.fieldLeftOut(field: fields[field].name), at: copy range)
        }
        return leftOut.isEmpty
    }

    /// Reports each argument that gives a field out of the struct's order: one the struct declares before a field
    /// an earlier argument gave. Returns whether the fields come in order.
    private func reportOutOfOrder(
        _ given: borrowing [GivenField],
        by arguments: borrowing [CallArgument],
        among fields: borrowing [Field],
    ) -> Bool {
        // Follow the arguments in order, with the latest field given so far.
        var latest: Int?
        var isInOrder = true
        for (argument, given) in zip(arguments, given) {
            // An argument that gives no field has no place in the order.
            guard let field = given.field else {
                continue
            }

            // A field declared before the latest one given so far comes too late, which is reported.
            if let latest, field < latest {
                let code = ErrorCode.fieldOutOfOrder(field: fields[field].name, after: fields[latest].name)
                errors.report(code, at: argument.location)
                isInOrder = false
            } else {
                // Any other field is the latest one given.
                latest = field
            }
        }
        return isInOrder
    }
}
