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

    /// Checks what each struct and enum among `topLevel`, the module's top-level declarations, declares, declares the
    /// table of the types they make, and returns it. `ids` gives the ID of the type each of them declares, nil for one
    /// whose name couldn't be declared. A type that can't be laid out is declared as such, and is left out of the
    /// table.
    func declare(
        _ topLevel: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
        in declarations: inout Declarations,
    ) -> TypeTable {
        // Check what each type holds.
        let declared = checkTypes(of: topLevel, withIDs: ids, in: declarations)

        // Only once what every type holds is known can the types that fail be told, and only once those are left out
        // can the others be laid out, to tell those too large to lie in memory.
        let failed = failedTypes(among: declared)
        let tooLarge = tooLargeTypes(among: declared, besides: failed)
        let unlaidOut = failed.union(tooLarge)

        // Declare the types that can't be laid out as such, and the table of the others.
        for id in unlaidOut {
            declarations.types.declareUnlaidOut(.structure(id))
        }
        let table = table(of: declared, besides: unlaidOut)
        declarations.types.declare(table)
        return table
    }

    /// Checks what every struct and enum declares, and returns each that has an ID, with what checking it found. `ids`
    /// follows the order of `topLevel`.
    private func checkTypes(
        of topLevel: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
        in declarations: borrowing Declarations,
    ) -> [DeclaredType] {
        // Check each declaration of a struct or an enum.
        var declared: [DeclaredType] = []
        for (declaration, typeID) in zip(copy topLevel, copy ids) {
            // Check what the type holds, by its kind. No other declaration makes a type.
            let id: StructID? = if case .structure(let id)? = typeID {
                id
            } else {
                nil
            }
            let checked: (body: CheckedBody, hasValidNames: Bool)
            switch declaration.kind {
            case .structure(let type):
                checked = checkStruct(type, id: id, in: declarations)
            case .enumeration(let type):
                checked = checkEnum(type, id: id, in: declarations)
            case .function, .failed:
                continue
            }

            // A type with no ID has its errors reported, and is declared no further.
            guard let id, let identifier = declaration.identifier else {
                continue
            }

            // IDs number the types that have them in order, so each type lies at its ID's index.
            precondition(id.index == declared.count, "a declared type lies at its ID's index")
            declared.append(DeclaredType(
                id: id,
                nameRange: identifier.location,
                body: checked.body,
                hasValidNames: checked.hasValidNames,
            ))
        }
        return declared
    }

    /// Checks the fields and members of one struct, `id` where it has an ID, and returns what checking its fields
    /// found, and whether each has a name of its own.
    private func checkStruct(
        _ type: borrowing StructDecl,
        id: borrowing StructID?,
        in declarations: borrowing Declarations,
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
            let type = checkType(of: field, declaredIn: id, in: declarations)

            // Keep what the checks found.
            let value = HeldValue(writtenType: field.type, type: type)
            fields.append(CheckedField(name: field.name, kind: kind(of: field), value: value))
        }

        // Report the members that rayoc doesn't support.
        reportMembers(type.members)
        return (.structure(fields), hasValidNames)
    }

    /// Checks the cases and members of one enum, `id` where it has an ID, and returns what checking its cases found,
    /// and whether each has a name of its own, and each value of a payload a label of its own.
    private func checkEnum(
        _ type: borrowing EnumDecl,
        id: borrowing StructID?,
        in declarations: borrowing Declarations,
    ) -> (CheckedBody, hasValidNames: Bool) {
        // Report members and an enum without cases, which rayoc doesn't support. A case that failed is still one.
        reportMembers(type.members)
        if type.cases.isEmpty, type.failedCases.isEmpty {
            errors.report(.unsupportedEmptyEnum, at: type.identifier.location)
        }

        // Check each case in turn, since each needs a name that none before it has.
        var names: Set<String> = []
        var hasValidNames = true
        var cases: [CheckedCase] = []
        for item in type.cases {
            // Each case has a name of its own.
            if !names.insert(item.name).inserted {
                errors.report(.alreadyDeclared(name: item.name), at: item.identifier.location)
                hasValidNames = false
            }
            if !errors.isNaming(item.name, at: item.identifier.location) {
                hasValidNames = false
            }

            // Check each value of its payload.
            var labels: Set<String> = []
            var payload: [CheckedPayloadValue] = []
            for part in item.payload {
                // No other value of the payload has its label.
                if let label = part.label, !labels.insert(label.text).inserted {
                    errors.report(.alreadyDeclared(name: label.text), at: label.location)
                    hasValidNames = false
                }

                // Keep its type, which must hold a value.
                let type = checkPayloadType(part.type, ofCase: item.name, declaredIn: id, in: declarations)
                let value = HeldValue(writtenType: part.type, type: type)
                payload.append(CheckedPayloadValue(label: part.label?.text, value: value))
            }
            cases.append(CheckedCase(name: item.name, payload: payload))
        }
        return (.enumeration(cases), hasValidNames)
    }

    /// The type that `written` names for a value of the payload of the case `name`, in the enum `id` where it has an
    /// ID, or nil where it isn't known. Reports a type that holds no value.
    private func checkPayloadType(
        _ written: borrowing TypeExpr,
        ofCase name: borrowing String,
        declaredIn id: borrowing StructID?,
        in declarations: borrowing Declarations,
    ) -> RayoType? {
        // Resolve the written type, which must hold a value.
        let type = declarations.resolve(copy written, insideBodyOf: copy id, reporting: errors)
        guard type != .void else {
            let code = ErrorCode.voidField(name: copy name, type: declarations.typeName(of: .void))
            errors.report(code, at: written.location)
            return nil
        }
        return type
    }

    /// Reports each of `members` that rayoc doesn't support, which is any but a function with a body.
    private func reportMembers(_ members: borrowing [Declaration]) {
        for member in copy members {
            // A member that failed to parse was reported already.
            if case .failed = member.kind {
                continue
            }

            // Report any member but a function with a body, at its name.
            if case .function(let function) = member.kind, case .body = function.implementation {
                continue
            }
            if let nameRange = member.identifier?.location {
                errors.report(.unsupportedMember, at: nameRange)
            }
        }
    }

    /// Reports `field`'s default value, if it has one, since rayoc doesn't support a field's default.
    private func reportDefault(of field: borrowing FieldDecl) {
        // A field's default is reported where it is written.
        if let defaultValue = field.defaultValue {
            errors.report(.fieldDefault, at: defaultValue.location)
        }
    }

    /// Whether `field`'s name is neither `_` nor one of `names`, the names of the fields before it, reporting it
    /// when it is. Adds the name to `names`.
    private func checkName(
        of field: borrowing FieldDecl,
        besides names: inout Set<String>,
    ) -> Bool {
        // A field named `_` is reported, and its name is checked no further.
        guard errors.isNaming(field.name, at: field.identifier.location) else {
            return false
        }

        // A field before it has the name already.
        guard names.insert(field.name).inserted else {
            errors.report(.alreadyDeclared(name: field.name), at: field.identifier.location)
            return false
        }
        return true
    }

    /// Checks `field`'s type, written in the header of the struct `id` where it has an ID, and returns it, nil where it
    /// isn't known. Reports a field with neither a type nor a default value, and one whose type holds no value.
    private func checkType(
        of field: borrowing FieldDecl,
        declaredIn id: borrowing StructID?,
        in declarations: borrowing Declarations,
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
        let type = declarations.resolve(written, insideBodyOf: copy id, reporting: errors)
        guard type != .void else {
            errors.report(.voidField(name: field.name, type: declarations.typeName(of: .void)), at: written.location)
            return nil
        }
        return type
    }

    /// The IDs of the types among `types`, which are indexed by `StructID`, that can't be laid out: each that holds a
    /// value whose type isn't known or that gives a part no name of its own, each that contains itself through what it
    /// holds at any depth, which is reported, and each that contains one of those.
    private func failedTypes(among types: borrowing [DeclaredType]) -> Set<StructID> {
        // A field or a case that failed was reported where it is written.
        let withFailedParts = (copy types).filter { type in
            !type.hasValidNames || type.body.held.contains { $0.type == nil }
        }

        // A type that contains itself is reported at its name.
        let containingItself = (copy types).filter { contained(in: $0, among: types).contains($0.id.index) }
        for type in containingItself {
            errors.report(.containsItself(name: type.id.name), at: type.nameRange)
        }

        // A type that contains one that failed fails with it, and reports nothing more.
        let failed = Set((withFailedParts + containingItself).map(\.id.index))
        let containingFailed = (copy types).filter { !contained(in: $0, among: types).isDisjoint(with: failed) }
        return Set((withFailedParts + containingItself + containingFailed).map(\.id))
    }

    /// The indices of the structs and enums that `type` holds, at any depth, among `types`, which are indexed by
    /// `StructID`. It holds one as a value, or as the elements of an array, which lie inside it.
    private func contained(
        in type: borrowing DeclaredType,
        among types: borrowing [DeclaredType],
    ) -> Set<Int> {
        // Search from the type on, until no type found holds a value left to search.
        var found: Set<Int> = []
        var unvisited = [copy type]
        while let next = unvisited.popLast() {
            for value in next.body.held {
                // Only a struct or an enum leads on.
                guard let type = value.type, case .named(.structure(let id)) = innermostElement(of: type) else {
                    continue
                }

                // A type found for the first time has what it holds searched in turn.
                if found.insert(id.index).inserted {
                    unvisited.append(types[id.index])
                }
            }
        }
        return found
    }

    /// The IDs of the types among `types`, which are indexed by `StructID`, whose sizes in bytes don't fit in an Int,
    /// leaving out those of `failed`, which can't be laid out at all.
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

    /// The table of the types that `types`, which are indexed by `StructID`, make, with none for those of `failed`.
    private func table(
        of types: borrowing [DeclaredType],
        besides failed: borrowing Set<StructID>,
    ) -> TypeTable {
        TypeTable(entries: types.map { failed.contains($0.id) ? nil : namedType(of: $0) })
    }

    /// The type that `type` makes, which holds no value whose type isn't known, since one that does fails.
    private func namedType(of type: borrowing DeclaredType) -> NamedType {
        switch type.body {
        case .structure(let fields):
            .structure(StructType(name: type.id.name, fields: fields.map(\.declared)))
        case .enumeration(let cases):
            .enumeration(EnumType(name: type.id.name, cases: cases.map(\.declared)))
        }
    }
}
