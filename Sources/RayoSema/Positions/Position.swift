import RayoCheckedModule
import RayoDiagnostics

/// A part of the code that takes a value, which decides what happens to a place that the source writes there bare.
enum Position: Sendable {
    /// A call's argument, given to the parameter.
    case argument(ArgumentParameter)
    /// The value a `consuming` method is called on, which its `self` owns.
    case consumedReceiver
    /// The value of a `let` or a `var`, which owns it. The keyword is the one that starts the declaration.
    case ownerDeclaration(keyword: String)
    /// The value of a `ref let`, which refers to a place.
    case referenceDeclaration
    /// The value of a `ref var`, which refers to a place that may change through it.
    case mutableReferenceDeclaration
    /// The value of a declaration of `_`, which declares no local, so nothing takes the value.
    case unnamedDeclaration
    /// The right side of `=`.
    case assignment
    /// The value that `_ =` drops.
    case drop
    /// The operand of `return`, or the value of a body that is one expression.
    case returned
    /// An element of an array literal.
    case arrayElement
    /// The value of an expression statement, which no code uses.
    case statement
    /// A value that is only read where it stands: an operand, a condition, an index, the value of a compound
    /// assignment, or the value a place starts from.
    case operand
    /// A direct subject can lend its place. A branch that supplies the subject must produce a value.
    case matchSubject(SubjectBorrow)
    /// The array that a `for` loop goes over, which lends its place where a match's subject does.
    case loopSubject(SubjectBorrow)

    /// The strongest borrow a statement accepts from its subject.
    enum SubjectBorrow: Sendable {
        case none
        case shared
        case mutable
    }

    /// Whether the position takes a Void value as it stands, since no code uses the value there.
    var takesVoid: Bool {
        switch self {
        case .statement,
            .drop,
            .returned,
            .unnamedDeclaration:
            true
        case .argument,
            .consumedReceiver,
            .ownerDeclaration,
            .referenceDeclaration,
            .mutableReferenceDeclaration,
            .assignment,
            .arrayElement,
            .operand,
            .matchSubject,
            .loopSubject:
            false
        }
    }

    /// What the position does with `place`, written bare there, and the error it reports where the source must write
    /// a mark before the place.
    func taking(_ place: borrowing GivenPlace) -> PlaceTaking {
        // Ask what the position does with a place that no temporary holds.
        let taking = takingFromPlace(place)

        // A part of a temporary, such as `makeEnemy().pos`, is a value that dies with its statement, so no mark is
        // written before it, and the position reports what `takingValue` says of a value no local holds.
        guard place.source.holder != .temporary else {
            return PlaceTaking(use: taking.use)
        }
        return taking
    }

    /// What the position does with a value that no local holds, such as a call's result or a part of one, which lies
    /// in the temporary that `temporary` spells as the source writes it.
    func takingValue(heldBy temporary: borrowing () -> String) -> ValueTaking {
        switch self {
        case .argument(let parameter):
            parameter.takingValue(heldBy: temporary)
        // A `ref let` refers to a place, and the value has none to refer to.
        case .referenceDeclaration:
            .takes(reporting: .referenceToValue)
        // Any other position takes the value as it stands.
        case .consumedReceiver,
            .ownerDeclaration,
            .mutableReferenceDeclaration,
            .unnamedDeclaration,
            .assignment,
            .drop,
            .returned,
            .arrayElement,
            .statement,
            .operand,
            .matchSubject,
            .loopSubject:
            .takes(reporting: nil)
        }
    }

    /// Whether the position is a parameter that borrows its argument for change, which takes only a place.
    var borrowsForChange: Bool {
        if case .argument(let parameter) = self {
            parameter.convention == .mutable
        } else {
            false
        }
    }

    /// Whether the position takes a value that no local holds with nothing to report, such as a place's value read
    /// and widened to the position's type.
    var takesAnyValue: Bool {
        // A `ref var` refers to the place itself, so no value stands in for it.
        if case .mutableReferenceDeclaration = self {
            return false
        }

        // Any other position says so itself. Only one that refuses the value spells its temporary, in an error this
        // question has no use for.
        return takingValue(heldBy: { "" }) == .takes(reporting: nil)
    }

    /// What the position does with `place`, and the error it reports, as it does where no temporary holds the place.
    private func takingFromPlace(_ place: borrowing GivenPlace) -> PlaceTaking {
        switch self {
        case .argument(let parameter):
            parameter.taking(place)
        // A receiver takes no mark, since the method's `consuming` says that the call takes its value.
        case .consumedReceiver:
            place.copiedOrMoved
        // A `ref let` may refer to the place instead.
        case .ownerDeclaration(let keyword):
            place.owned(hasOtherRemedy: true) { .ownerBorrowsPlace(keyword: keyword, marks: $0) }
        case .referenceDeclaration:
            place.referenced
        // A `ref var` is reported as unsupported, so the place it refers to reports nothing more.
        case .mutableReferenceDeclaration:
            PlaceTaking(use: .borrow)
        case .assignment, .drop:
            place.owned { .assignmentBorrowsPlace(marks: $0) }
        case .returned:
            place.owned { .unmarkedReturnedPlace(type: place.typeName(), marks: $0) }
        case .arrayElement:
            place.owned { .unmarkedArrayElement(type: place.typeName(), marks: $0) }
        // Only an enum can be matched. Any other subject is reported as not being one, so it needs no mark.
        case .matchSubject(let borrow):
            if place.holdsEnum {
                place.owned(lendable: borrow != .none, mutable: borrow == .mutable) { .bareEnumSubject(marks: $0) }
            } else {
                place.copiedOrLent
            }
        // Only an array comes here, since the loop reports a subject of any other type before.
        case .loopSubject(let borrow):
            place.owned(lendable: borrow != .none, mutable: borrow == .mutable) { .bareArraySubject(marks: $0) }
        // These only read the value: a declaration of `_` is reported, and declares no local to take it, so it reports
        // nothing of the place.
        case .unnamedDeclaration, .statement, .operand:
            place.copiedOrLent
        }
    }
}

/// The parameter a call's argument is given to, as a position.
struct ArgumentParameter: Sendable {
    /// The name the call writes for what it calls, such as `show`, `Enemy` or `.init`, for an error to name it by.
    var callee: String
    var convention: ParameterConvention
    private var kind: ParameterKind
    /// What the parameter does with a value that no local holds, where it is lent its argument.
    private var lentTemporary: LentTemporary
    /// Whether a function of the callee's name, among those whose labels and types the call's arguments fit, borrows
    /// the argument, so that a `&` of it reaches that function.
    private var isBorrowedByOverload: Bool

    init(
        callee: consuming String,
        convention: consuming ParameterConvention,
        kind: consuming ParameterKind,
        lentTemporary: consuming LentTemporary,
        isBorrowedByOverload: consuming Bool,
    ) {
        self.callee = callee
        self.convention = convention
        self.kind = kind
        self.lentTemporary = lentTemporary
        self.isBorrowedByOverload = isBorrowedByOverload
    }

    /// What the parameter does with `place`, and the error it reports, as it does where a local holds the place.
    fileprivate func taking(_ place: borrowing GivenPlace) -> PlaceTaking {
        switch (convention, kind) {
        // A borrowing parameter is lent the place, whatever its type.
        case (.borrowed, _):
            PlaceTaking(use: .lend)
        // Every lend for change is written with `mutable`, so the parameter takes no place without it.
        case (.mutable, _):
            PlaceTaking(use: nil, error: PlaceError(unmarkedLendForChange(of: place)))
        // An owning parameter takes a place with `consume` or `copy`, which say what the call does with it, and `&`
        // reaches another function of the name that borrows it.
        case (.owned, .function):
            place.owned(lendable: isBorrowedByOverload) {
                .unmarkedOwnedArgument(name: callee, type: place.typeName(), marks: $0)
            }
        // `.init(repeating:)` reads the value, and copies it into each element.
        case (.owned, .repeatedElement):
            place.copiedOrLent
        }
    }

    /// What the parameter does with a value that no local holds, which lies in the temporary `temporary` spells.
    fileprivate func takingValue(heldBy temporary: borrowing () -> String) -> ValueTaking {
        switch (convention, lentTemporary) {
        // An owning parameter takes the value itself, and is lent no temporary.
        case (.owned, _):
            .takes(reporting: nil)
        // The temporary's address would outlive it, whether the parameter is lent it shared or for change.
        case (_, .refused):
            .refused(.addressOfTemporary(temporary: temporary()))
        // Changing a temporary would do nothing, since it dies with its statement.
        case (.mutable, _):
            .refused(.assignToTemporary(temporary: temporary()))
        // A temporary is lent only to a parameter that is lent temporaries, as a built-in's is.
        case (.borrowed, .lent):
            .takes(reporting: nil)
        case (.borrowed, .unsupported):
            .takes(reporting: .unsupportedLentValue)
        }
    }

    /// The error at `place`, given bare to the parameter, which borrows it for change, naming the `mutable` to write.
    private func unmarkedLendForChange(of place: borrowing GivenPlace) -> ErrorCode {
        let type = convention.reference + "\(place.typeName())"
        return .unmarkedMutableLend(name: callee, type: type, place: place.spelling())
    }
}

private extension GivenPlace {
    /// The place as a `ref let` takes it, which reports the `&` the source must write before it. The `ref let` refers
    /// to the place all the same, so the error leaves the body its meaning; a copy of an implicitly copyable value
    /// would be a value, which no `ref let` refers to.
    var referenced: PlaceTaking {
        PlaceTaking(use: .borrow, error: PlaceError(.unreferencedPlace(place: spelling()), keepsMeaning: true))
    }

    /// A copy of the place's value where its type is implicitly copyable, and a lend of the place where it isn't.
    var copiedOrLent: PlaceTaking {
        PlaceTaking(use: copyability == .implicit ? .copy : .lend)
    }

    /// The place's value as a position takes it that owns what it takes: a copy where its type is implicitly copyable,
    /// and the value itself, moved out of the place, where it isn't.
    var copiedOrMoved: PlaceTaking {
        PlaceTaking(use: copyability == .implicit ? .copy : .move)
    }

    /// The place as a position takes it that owns what it takes, and whose source must say how. Where the value isn't
    /// implicitly copyable, nothing written says whether to copy it or move it, which is the error `code` gives for the
    /// marks that fit. A position that also accepts borrows names the ones that fit, and `code` may name a remedy of
    /// its own where `hasOtherRemedy` says so.
    func owned(
        lendable: consuming Bool = false,
        mutable: consuming Bool = false,
        hasOtherRemedy: consuming Bool = false,
        as code: borrowing (PlaceMarks) -> ErrorCode,
    ) -> PlaceTaking {
        // An implicitly copyable value is copied without a mark.
        var taking = copiedOrMoved
        guard taking.use == .move else {
            return taking
        }

        // Any other needs one of the marks that fit. Where nothing does, the place is moved from as `consume` would
        // move from it, and the check of moves says why it can't be.
        let marks = PlaceMarks(
            spelling(),
            mayMove: source.allowsMove,
            mayCopy: copyability != .moveOnly,
            mayLend: lendable,
            mayLendForChange: mutable,
        )
        if !marks.isEmpty || hasOtherRemedy {
            taking.error = PlaceError(code(marks))
        }
        return taking
    }
}
