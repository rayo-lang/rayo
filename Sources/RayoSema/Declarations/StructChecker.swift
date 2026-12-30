import RayoCheckedModule
import RayoDiagnostics
import RayoSyntax
import RayoSource

/// Checks structs and enums together so a cycle through fields and payloads is caught before layout.
struct StructChecker {
    /// A struct or an enum whose declaration took its name, with what checking it found.
    private struct DeclaredType {
        var id: StructID
        var nameRange: SourceLocation
        var body: CheckedBody
        /// Whether no name it gives a part is `_`, or another's of its kind.
        var hasValidNames: Bool
        var listed: ListedCopyability
        /// Whether its body declares a `deinit`, one that failed to parse included.
        var declaresDeinit: Bool
    }

    /// What checking a type's fields or cases found, in declaration order.
    private enum CheckedBody {
        case structure([CheckedField])
        case enumeration([CheckedCase])

        /// Each value that a value of the type may hold: its fields', or those of all its cases' payloads.
        var held: [HeldValue] {
            switch self {
            case .structure(let fields):
                fields.map(\.value)
            case .enumeration(let cases):
                cases.flatMap { $0.payload.map(\.value) }
            }
        }
    }

    private struct CheckedField {
        var name: String
        var kind: Field.Kind
        var value: HeldValue

        /// The field of the struct's type, whose own type is known.
        var declared: Field {
            Field(name: name, kind: kind, type: value.knownType)
        }
    }

    private struct CheckedCase {
        var name: String
        var payload: [CheckedPayloadValue]

        /// The case of the enum's type, whose payload's types are known.
        var declared: EnumCase {
            EnumCase(name: name, payload: payload.map { PayloadValue(label: $0.label, type: $0.value.knownType) })
        }
    }

    private struct CheckedPayloadValue {
        var label: String?
        var value: HeldValue
    }

    /// A value that a value of the type holds.
    private struct HeldValue {
        /// The type as the source writes it, or nil where it writes none.
        var writtenType: TypeExpr?
        /// The type, or nil where it isn't known.
        var type: RayoType?

        /// The type, where a type that didn't fail holds the value.
        var knownType: RayoType {
            // A type that holds a value whose type isn't known failed.
            guard let type else {
                preconditionFailure("a type that holds a value of no known type makes no type")
            }
            return type
        }
    }

    let errors: ErrorList
    /// Finds the types that fields and payloads name, among the module's names alone, since none is laid out yet.
    let resolver: TypeResolver<TypeNames>

    /// The types of the prelude, laid out, which come before the module's in the program's table.
    private var preludeTable: TypeTable { resolver.prelude.table }

    /// Checks what each struct and enum among `topLevel`, the module's top-level declarations, declares, and returns
    /// the types they make, laid out. `ids` gives the ID of the type each of them declares, nil for one whose name
    /// couldn't be declared.
    func layOut(
        _ topLevel: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
    ) -> NamedTypes {
        // Check what each type holds.
        let declared = checkTypes(of: topLevel, withIDs: ids)

        // Only once what every type holds is known can the types that fail be told, and only once those are left out
        // can the others be laid out, to tell those too large to lie in memory.
        let failed = failedTypes(among: declared)
        let tooLarge = tooLargeTypes(among: declared, besides: failed)
        let unlaidOut = failed.union(tooLarge)

        // Lay out the others, which tell whether each that lists 'Copyable' is.
        let table = table(of: declared, besides: unlaidOut)
        confirmCopyable(declared.filter { !unlaidOut.contains($0.id) }, laidOutIn: table)
        return NamedTypes(
            names: resolver.types,
            unlaidOut: Set(unlaidOut.map(TypeID.structure)),
            table: table,
        )
    }

    /// Reports each of `types`, laid out in `table`, that lists `Copyable` and holds what makes it move-only.
    private func confirmCopyable(_ types: borrowing [DeclaredType], laidOutIn table: borrowing TypeTable) {
        for type in copy types {
            // A type that doesn't list the protocol asks for no confirmation.
            guard let confirmation = type.listed.confirmation,
                  let part = table.moveOnlyPart(of: .named(.structure(type.id))) else {
                continue
            }

            // Name the type to blame.
            let name = resolver.typeName(of: .named(.structure(type.id)))
            let blamed = resolver.typeName(of: .named(.structure(part.type)))
            let cause = MoveOnlyCause(path: part.path, type: blamed, reason: part.reason)
            errors.report(.listedCopyableIsMoveOnly(type: name, cause: cause), at: confirmation)
        }
    }

    /// Checks what every struct and enum declares, and returns each that has an ID, with what checking it found. `ids`
    /// follows the order of `topLevel`.
    private func checkTypes(
        of topLevel: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
    ) -> [DeclaredType] {
        // Check each declaration of a struct or an enum.
        var declared: [DeclaredType] = []
        for (declaration, typeID) in zip(copy topLevel, copy ids) {
            // Check what the type lists and holds, by its kind. No other declaration makes a type.
            let id: StructID? = if case .structure(let id)? = typeID {
                id
            } else {
                nil
            }
            let conformances = ConformanceChecker(errors: errors, resolver: resolver)
            let listed: ListedCopyability
            let checked: (body: CheckedBody, hasValidNames: Bool)
            switch declaration.kind {
            case .structure(let type):
                checked = checkStruct(type, id: id)
                listed = conformances.check(type.conformances)
            case .enumeration(let type):
                listed = conformances.check(type.conformances)
                checked = checkEnum(type, id: id)
            case .function,
                .initializer,
                .deinitializer,
                .failed:
                continue
            }

            // A type with no ID has its errors reported, and is declared no further.
            guard let id, let identifier = declaration.identifier else {
                continue
            }

            // IDs number the types that have them in order, so each type lies where its ID says.
            precondition(place(of: id) == declared.count, "a declared type lies where its ID says")
            declared.append(DeclaredType(
                id: id,
                nameRange: identifier.location,
                body: checked.body,
                hasValidNames: checked.hasValidNames,
                listed: listed,
                declaresDeinit: declaration.members.contains(where: \.isDeinit),
            ))
        }
        return declared
    }

    /// Checks the fields of one struct, `id` where it has an ID, and returns what checking them found, and whether each
    /// has a name of its own.
    private func checkStruct(
        _ type: borrowing StructDecl,
        id: borrowing StructID?,
    ) -> (CheckedBody, hasValidNames: Bool) {
        // Check each field in turn, since each needs a name that none before it has.
        var names: Set<String> = []
        var hasValidNames = true
        var fields: [CheckedField] = []
        for field in type.fields {
            // Check the field's name, its default value and its type.
            if !checkName(of: field, besides: &names) {
                hasValidNames = false
            }
            reportDefault(of: field)
            let type = checkType(of: field, declaredIn: id)

            // Keep what the checks found.
            let value = HeldValue(writtenType: field.type, type: type)
            fields.append(CheckedField(name: field.name, kind: kind(of: field), value: value))
        }
        return (.structure(fields), hasValidNames)
    }

    /// Checks the cases of one enum, `id` where it has an ID, and returns what checking them found, and whether each
    /// has a name of its own, and each value of a payload a label of its own.
    private func checkEnum(
        _ type: borrowing EnumDecl,
        id: borrowing StructID?,
    ) -> (CheckedBody, hasValidNames: Bool) {
        // Report an enum without cases, which rayoc doesn't support. A case that failed is still one.
        if type.cases.isEmpty, type.failedCases.isEmpty {
            errors.report(.unsupportedEmptyEnum, at: type.identifier.location)
        }

        // Check each case in turn, since each needs a name that none before it has.
        var names: Set<String> = []
        var hasValidNames = true
        var cases: [CheckedCase] = []
        for item in type.cases {
            // Each case has a name of its own.
            if !checkName(of: item, besides: &names) {
                hasValidNames = false
            }

            // Check each value of its payload.
            var labels: Set<String> = []
            var payload: [CheckedPayloadValue] = []
            for part in item.payload {
                // A label, where the value has one, is a name that no value before it has.
                if let label = part.label, !checkLabel(label, besides: &labels) {
                    hasValidNames = false
                }

                // Keep its type, which must hold a value.
                let type = checkPayloadType(part.type, ofCase: item.name, declaredIn: id)
                let value = HeldValue(writtenType: part.type, type: type)
                payload.append(CheckedPayloadValue(label: part.label?.text.withoutBackticks, value: value))
            }
            cases.append(CheckedCase(name: item.name, payload: payload))
        }
        return (.enumeration(cases), hasValidNames)
    }

    /// Whether `label`, which a value of a payload has, is neither `_` nor one of `labels`, those of the values before
    /// it, reporting it when it is. Adds the label to `labels`.
    private func checkLabel(
        _ label: borrowing Identifier,
        besides labels: inout Set<String>,
    ) -> Bool {
        // A label `_` is reported, and checked no further.
        guard label.text != "_" else {
            errors.report(.underscoreCaseLabel, at: label.location)
            return false
        }

        // A value before it has the label already.
        guard labels.insert(label.text).inserted else {
            errors.report(.alreadyDeclared(name: label.text), at: label.location)
            return false
        }
        return true
    }

    /// The type that `written` names for a value of the payload of the case `name`, in the enum `id` where it has an
    /// ID, or nil where it isn't known. Reports a type that holds no value.
    private func checkPayloadType(
        _ written: borrowing TypeExpr,
        ofCase name: borrowing String,
        declaredIn id: borrowing StructID?,
    ) -> RayoType? {
        // Resolve the written type, which must hold a value.
        let type = resolve(written, heldBy: id)
        guard type != .void else {
            let code = ErrorCode.voidField(name: copy name, type: resolver.typeName(of: .void))
            errors.report(code, at: written.location)
            return nil
        }
        return type
    }

    /// Reports `field`'s default value, if it has one, since rayoc doesn't support a field's default.
    private func reportDefault(of field: borrowing FieldDecl) {
        // A field's default is reported where it is written.
        if let defaultValue = field.defaultValue {
            errors.report(.fieldDefault, at: defaultValue.location)
        }
    }

    /// Whether the name of `part`, a field or a case, is neither `_` nor one of `names`, those of the parts before
    /// it, reporting it when it is. Adds the name to `names`.
    private func checkName(
        of part: borrowing some NamedDeclaration,
        besides names: inout Set<String>,
    ) -> Bool {
        // A part named `_` is reported, and its name is checked no further.
        guard errors.isNaming(part.name, at: part.identifier.location) else {
            return false
        }

        // A part before it has the name already.
        guard names.insert(part.name).inserted else {
            errors.report(.alreadyDeclared(name: part.name), at: part.identifier.location)
            return false
        }
        return true
    }

    /// Checks `field`'s type, written in the header of the struct `id` where it has an ID, and returns it, nil where it
    /// isn't known. Reports a field with neither a type nor a default value, and one whose type holds no value.
    private func checkType(
        of field: borrowing FieldDecl,
        declaredIn id: borrowing StructID?,
    ) -> RayoType? {
        // A field that writes no type has none to check.
        guard let written = field.type else {
            // A field with no default value needs its type written; one with a default, which is reported apart,
            // would take its type from the default.
            if field.defaultValue == nil {
                errors.report(.missingFieldType(name: field.name), at: field.identifier.location)
            }
            return nil
        }

        // Resolve the written type, which must hold a value, as Void doesn't.
        let type = resolve(written, heldBy: id)
        guard type != .void else {
            errors.report(.voidField(name: field.name, type: resolver.typeName(of: .void)), at: written.location)
            return nil
        }
        return type
    }

    /// The type that `written` names for a value that the type `id` holds, or nil where it isn't known, or after
    /// reporting one that names no type.
    private func resolve(_ written: borrowing TypeExpr, heldBy id: borrowing StructID?) -> RayoType? {
        // A type that couldn't take its name was reported there, and has no ID for its `Self` to find.
        guard let id = copy id else {
            guard written.innermostName != Keyword.Self.rawValue else {
                return nil
            }
            return resolver.resolve(written, insideBodyOf: nil, reporting: errors)
        }

        // A type that points to a value of its own name points to itself, as a list's node does, even where another
        // declaration has the name. One that holds such a value can't mean itself, so its name finds what it can.
        let isOwn = !resolver.types.isRefused(id.name, inBodyOf: .structure(id))
        let held = isOwn ? written.namingSelfInPointees(for: id.name) : copy written
        return resolver.resolve(held, insideBodyOf: .named(.structure(id)), reporting: errors)
    }

    /// The place of the type `id` among the module's types, which is negative for one of the prelude's.
    private func place(of id: borrowing StructID) -> Int {
        id.index - preludeTable.nextIndex
    }

    /// The IDs of the types among `types`, the module's in the order of their IDs, that can't be laid out: each that
    /// holds a value whose type isn't known or that gives a part no name of its own, each that contains itself through
    /// what it holds at any depth or holds other types too deep, which is reported, and each that contains one of
    /// those.
    private func failedTypes(among types: borrowing [DeclaredType]) -> Set<StructID> {
        // A field or a case that failed was reported where it is written.
        var hasFailed = types.map { type in
            !type.hasValidNames || type.body.held.contains { $0.type == nil }
        }

        // A type fails where it contains itself, holds others past the limit, or holds one that failed.
        let limit = NestingKind.containmentLimit
        var levels = Array(repeating: 1, count: types.count)
        var containsItself = Array(repeating: false, count: types.count)
        var holdsTooDeep = Array(repeating: false, count: types.count)
        let held = types.map(heldTypes)
        for group in ContainmentSearch.groups(of: held) {
            // Types that share a group contain one another, and a type alone in its group contains itself only where
            // it holds itself.
            let isCycle = group.count > 1 || group.contains { held[$0].contains($0) }

            // Each type of another group that one of these holds was judged with its own group, which came before.
            for type in group {
                containsItself[type] = isCycle
                hasFailed[type] = hasFailed[type] || isCycle || held[type].contains { hasFailed[$0] }

                // A type that holds one that failed isn't measured, so only the first past the limit is reported.
                if !hasFailed[type] {
                    levels[type] += held[type].map { levels[$0] }.max() ?? 0
                    holdsTooDeep[type] = levels[type] > limit
                    hasFailed[type] = holdsTooDeep[type]
                }
            }
        }

        // Report each type that contains itself or holds others too deep at its name, in declaration order. One that
        // holds a type that failed reports nothing more.
        for type in copy types {
            let place = place(of: type.id)
            if containsItself[place] {
                errors.report(.containsItself(name: type.id.name), at: type.nameRange)
            } else if holdsTooDeep[place] {
                errors.report(.holdsTooDeep(name: type.id.name, limit: limit), at: type.nameRange)
            }
        }
        return Set((copy types).map(\.id).filter { hasFailed[place(of: $0)] })
    }

    /// The place of each struct and enum of the module that `type` holds, as a value or as the elements of an array,
    /// which lie inside it. A type of the prelude is left out, since it is laid out, and holds none of the module's.
    private func heldTypes(of type: borrowing DeclaredType) -> [Int] {
        type.body.held.compactMap { value in
            // Only a struct or an enum holds others.
            guard let type = value.type, case .named(.structure(let id)) = innermostElement(of: type) else {
                return nil
            }
            let place = place(of: id)
            return place >= 0 ? place : nil
        }
    }

    /// The IDs of the types among `types`, the module's in the order of their IDs, whose sizes in bytes don't fit in an
    /// Int, leaving out those of `failed`, which can't be laid out at all.
    private func tooLargeTypes(
        among types: borrowing [DeclaredType],
        besides failed: borrowing Set<StructID>,
    ) -> Set<StructID> {
        // Lay out every type that can be, to find those whose size doesn't fit.
        let table = table(of: types, besides: failed)
        let laidOut = (copy types).filter { !failed.contains($0.id) }
        let tooLarge = laidOut.filter { !table.fitsInMemory(.named(.structure($0.id))) }

        // Report each.
        for type in tooLarge {
            reportTooLarge(type, laidOutIn: table)
        }
        return Set(tooLarge.map(\.id))
    }

    /// Reports `type`, which is too large to lie in memory, as `table` lays it out: at each array it holds whose
    /// elements fit but whose size doesn't, or at its name where each value it holds fits but not all together. A value
    /// too large because of a struct or an enum it holds was reported at that type.
    private func reportTooLarge(_ type: borrowing DeclaredType, laidOutIn table: borrowing TypeTable) {
        // Report each array that is too large by its own count.
        var everyValueFits = true
        for value in type.body.held {
            // A type whose declaration didn't fail knows the type of each value it holds.
            guard let held = value.type, !table.fitsInMemory(held) else {
                continue
            }

            // Any other value too large holds a type that is, which was reported there.
            everyValueFits = false
            if case .array = held, table.fitsInMemory(innermostElement(of: held)), let written = value.writtenType {
                errors.report(.arrayTooLarge, at: written.location)
            }
        }

        // Values that each fit can still be too large together.
        if everyValueFits {
            errors.report(.structTooLarge(name: type.id.name), at: type.nameRange)
        }
    }

    /// The kind of field that `field`'s keyword declares.
    private func kind(of field: borrowing FieldDecl) -> Field.Kind {
        switch field.kind {
        case .var:
            .var
        case .let:
            .let
        }
    }

    /// The innermost element type of `type`, where it is an array, of arrays at any depth, and otherwise `type`.
    private func innermostElement(of type: borrowing RayoType) -> RayoType {
        if case .array(_, let element) = copy type {
            innermostElement(of: element)
        } else {
            copy type
        }
    }

    /// The table of the prelude's types and of those that `types`, the module's in the order of their IDs, make, with
    /// none for those of `failed`.
    private func table(
        of types: borrowing [DeclaredType],
        besides failed: borrowing Set<StructID>,
    ) -> TypeTable {
        preludeTable.adding(types.map { failed.contains($0.id) ? nil : namedType(of: $0) })
    }

    /// The type that `type` makes, which holds no value whose type isn't known, since one that does fails.
    private func namedType(of type: borrowing DeclaredType) -> NamedType {
        switch type.body {
        case .structure(let fields):
            .structure(StructType(
                name: type.id.name,
                fields: fields.map(\.declared),
                optsOutOfCopying: type.listed.optsOut,
                declaresDeinit: type.declaresDeinit,
            ))
        case .enumeration(let cases):
            .enumeration(EnumType(
                name: type.id.name,
                cases: cases.map(\.declared),
                optsOutOfCopying: type.listed.optsOut,
                declaresDeinit: type.declaresDeinit,
            ))
        }
    }
}

private extension Declaration {
    /// Whether the declaration is a `deinit`, also one that failed to parse.
    var isDeinit: Bool {
        switch kind {
        case .deinitializer:
            true
        case .failed(let failed):
            failed.kind == .deinitializer
        case .function,
            .initializer,
            .structure,
            .enumeration:
            false
        }
    }
}
