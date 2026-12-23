import RayoCheckedModule
import RayoDiagnostics
import RayoSyntax
import RayoSource

/// Checks structs and enums together so a cycle through fields and payloads is caught before layout.
struct StructChecker {
    /// A struct whose declaration took its name, with what checking each of its fields found, in declaration order.
    private struct DeclaredStruct {
        var id: StructID
        var nameRange: SourceLocation
        var writtenTypes: [TypeExpr?]
        var fields: [CheckedField]
        var cases: [EnumCase]?
        var hasValidNames = true
    }

    /// What checking a field's declaration found.
    private struct CheckedField {
        var name: String
        var kind: Field.Kind
        /// The type, or nil where it isn't known.
        var type: RayoType?
        /// Whether the name is neither `_` nor another field's.
        var hasOwnName: Bool
    }

    let errors: ErrorList

    /// Checks the fields and members of each struct among `topLevel`, the module's top-level declarations, declares the
    /// table of the types they make, and returns it. `ids` gives the ID of the type each of them declares, nil for a
    /// struct whose name couldn't be declared. A struct that can't be laid out is declared as such, and makes no type.
    func declare(
        _ topLevel: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
        in declarations: inout Declarations,
    ) -> TypeTable {
        // Check what each struct holds.
        let declared = checkStructs(of: topLevel, withIDs: ids, in: declarations)

        // Only once every struct's fields are known can the structs that fail be told, and only once those are left
        // out can the others be laid out, to tell those too large to lie in memory.
        let failed = failedStructs(among: declared)
        let tooLarge = tooLargeStructs(among: declared, besides: failed)
        let unlaidOut = failed.union(tooLarge)

        // Declare the structs that can't be laid out as such, and the table of the others.
        for id in unlaidOut {
            declarations.types.declareUnlaidOut(.structure(id))
        }
        let table = types(of: declared, besides: unlaidOut)
        declarations.types.declare(table)
        return table
    }

    /// Checks every struct's fields and members, and returns each struct that has an ID, with what checking its
    /// fields found. `ids` follows the order of `topLevel`.
    private func checkStructs(
        of topLevel: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
        in declarations: borrowing Declarations,
    ) -> [DeclaredStruct] {
        // Check each declaration of a struct or an enum.
        var declared: [DeclaredStruct] = []
        for (declaration, id) in zip(copy topLevel, copy ids) {
            // An enum has its cases checked.
            let structID: StructID? = if case .structure(let structID)? = id {
                structID
            } else {
                nil
            }
            if case .enumeration(let type) = declaration.kind {
                if let checked = checkEnum(type, id: structID, in: declarations) {
                    declared.append(checked)
                }
                continue
            }

            // A struct has its fields and members checked, and no other declaration has any.
            guard case .structure(let declaration) = declaration.kind else {
                continue
            }
            let fields = checkFields(of: declaration, declaredIn: structID, in: declarations)
            reportMembers(declaration.members)

            // A struct with no ID has its fields checked and its members reported, and is declared no further.
            guard let id = structID else {
                continue
            }

            // IDs number the structs that have them in order, so each struct lies at its ID's index.
            precondition(id.index == declared.count, "a declared struct lies at its ID's index")
            declared.append(DeclaredStruct(
                id: id,
                nameRange: declaration.identifier.location,
                writtenTypes: declaration.fields.map(\.type),
                fields: fields,
            ))
        }
        return declared
    }

    /// Checks the fields of one struct, `id` where it has an ID, and returns what checking each found.
    private func checkFields(
        of declaration: borrowing StructDecl,
        declaredIn id: borrowing StructID?,
        in declarations: borrowing Declarations,
    ) -> [CheckedField] {
        // Check each field in turn, since each needs a name that none before it has.
        var names: Set<String> = []
        var fields: [CheckedField] = []
        for field in declaration.fields {
            // Check the field's name, its default value and its type.
            let hasOwnName = checkName(of: field, besides: &names)
            reportDefault(of: field)
            let type = checkType(of: field, declaredIn: id, in: declarations)

            // Keep what each check found.
            fields.append(CheckedField(name: field.name, kind: kind(of: field), type: type, hasOwnName: hasOwnName))
        }
        return fields
    }

    /// Checks the cases and members of one enum, `id` where it has an ID, and returns what checking its cases found: a
    /// field for the tag and one for each value of a payload.
    private func checkEnum(
        _ type: borrowing EnumDecl,
        id: consuming StructID?,
        in declarations: borrowing Declarations,
    ) -> DeclaredStruct? {
        // Report members and an enum without cases, which rayoc doesn't support. A case that failed is still one.
        reportMembers(type.members)
        if type.cases.isEmpty, type.failedCases.isEmpty {
            errors.report(.unsupportedEmptyEnum, at: type.identifier.location)
        }

        // The tag comes before every payload.
        let tag = EnumCase.tagType(forCount: type.cases.count)
        var fields = [CheckedField(name: "$tag", kind: .let, type: .scalar(tag), hasOwnName: true)]
        var written: [TypeExpr?] = [nil]

        // Check each case, whose payload takes the fields after those of the cases before it.
        var names: Set<String> = []
        var cases: [EnumCase] = []
        var hasValidNames = true
        for item in type.cases {
            // Each case has a name of its own.
            if !names.insert(item.name).inserted {
                errors.report(.alreadyDeclared(name: item.name), at: item.identifier.location)
                hasValidNames = false
            }
            if !errors.isNaming(item.name, at: item.identifier.location) {
                hasValidNames = false
            }

            // Its fields start after those added so far.
            let payloadLabels = item.payload.map(\.label?.text)
            cases.append(EnumCase(name: item.name, labels: consume payloadLabels, startingAt: fields.count))

            // Add a field for each value of its payload.
            var labels: Set<String> = []
            for part in item.payload {
                // No other value of the payload has its label.
                if let label = part.label, !labels.insert(label.text).inserted {
                    errors.report(.alreadyDeclared(name: label.text), at: label.location)
                    hasValidNames = false
                }

                // Check its type, and add its field under a name that no source can write.
                let type = checkPayloadType(part.type, ofCase: item.name, declaredIn: id, in: declarations)
                let name = "$\(fields.count)"
                fields.append(CheckedField(name: name, kind: .var, type: type, hasOwnName: true))
                written.append(part.type)
            }
        }

        // An enum with no ID is declared no further.
        guard let id else {
            return nil
        }
        return DeclaredStruct(
            id: id,
            nameRange: type.identifier.location,
            writtenTypes: consume written,
            fields: consume fields,
            cases: consume cases,
            hasValidNames: hasValidNames,
        )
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

    /// The IDs of the structs among `structs`, which are indexed by `StructID`, that can't be laid out: each with a
    /// field whose type isn't known or that has no name of its own, each that contains itself through its fields at
    /// any depth, which is reported, and each that contains one of those.
    private func failedStructs(among structs: borrowing [DeclaredStruct]) -> Set<StructID> {
        // A field that failed was reported where it is written.
        let withFailedFields = (copy structs).filter { type in
            !type.hasValidNames || type.fields.contains { $0.type == nil || !$0.hasOwnName }
        }

        // A struct that contains itself is reported at its name.
        let containingItself = (copy structs).filter { contained(in: $0, among: structs).contains($0.id.index) }
        for structure in containingItself {
            errors.report(.containsItself(name: structure.id.name), at: structure.nameRange)
        }

        // A struct that contains one that failed fails with it, and reports nothing more.
        let failed = Set((withFailedFields + containingItself).map(\.id.index))
        let containingFailed = (copy structs).filter { !contained(in: $0, among: structs).isDisjoint(with: failed) }
        return Set((withFailedFields + containingItself + containingFailed).map(\.id))
    }

    /// The indices of the structs that `structure`'s fields hold, at any depth, among `structs`, which are indexed
    /// by `StructID`. A field holds a struct as its value, or as the elements of an array, which lie inside it.
    private func contained(
        in structure: borrowing DeclaredStruct,
        among structs: borrowing [DeclaredStruct],
    ) -> Set<Int> {
        // Search from the struct on, until no struct found has fields left to search.
        var found: Set<Int> = []
        var unvisited = [copy structure]
        while let next = unvisited.popLast() {
            for field in next.fields {
                // Only a field that holds a struct leads on.
                guard let type = field.type, case .named(.structure(let id)) = innermostElement(of: type) else {
                    continue
                }

                // A struct found for the first time has its own fields searched in turn.
                if found.insert(id.index).inserted {
                    unvisited.append(structs[id.index])
                }
            }
        }
        return found
    }

    /// The IDs of the structs among `structs`, which are indexed by `StructID`, whose sizes in bytes don't fit in an
    /// Int, leaving out those of `failed`, which can't be laid out at all.
    private func tooLargeStructs(
        among structs: borrowing [DeclaredStruct],
        besides failed: borrowing Set<StructID>,
    ) -> Set<StructID> {
        // Lay out every struct that can be, to find those whose size doesn't fit.
        let table = types(of: structs, besides: failed)
        let laidOut = (copy structs).filter { !failed.contains($0.id) }
        let tooLarge = laidOut.filter { !table.fitsInMemory(.named(.structure($0.id))) }

        // Report each.
        for structure in tooLarge {
            reportTooLarge(structure, laidOutIn: table)
        }
        return Set(tooLarge.map(\.id))
    }

    /// Reports `structure`, which is too large to lie in memory, as `table` lays it out: at each array field whose
    /// elements fit but whose size doesn't, or at its name where each field fits but not all together. A field too
    /// large because of a struct it holds was reported at that struct.
    private func reportTooLarge(_ structure: borrowing DeclaredStruct, laidOutIn table: borrowing TypeTable) {
        // Report each array that is too large by its own count.
        var everyFieldFits = true
        for (declaration, checked) in zip(structure.writtenTypes, structure.fields) {
            // A struct whose declaration didn't fail knows each field's type.
            guard let type = checked.type, !table.fitsInMemory(type) else {
                continue
            }

            // Any other field too large holds a struct that is, which was reported there.
            everyFieldFits = false
            if case .array = type, table.fitsInMemory(innermostElement(of: type)), let written = declaration {
                errors.report(.arrayTooLarge, at: written.location)
            }
        }

        // Fields that each fit can still be too large together.
        if everyFieldFits {
            errors.report(.structTooLarge(name: structure.id.name), at: structure.nameRange)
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

    /// The types `structs` make, which are indexed by `StructID`, with none for those of `failed`.
    private func types(
        of structs: borrowing [DeclaredStruct],
        besides failed: borrowing Set<StructID>,
    ) -> TypeTable {
        TypeTable(entries: structs.map { failed.contains($0.id) ? nil : type(of: $0) })
    }

    /// The type `structure` makes, or nil where the type of one of its fields isn't known.
    private func type(of structure: borrowing DeclaredStruct) -> StructType? {
        // Make a field of each whose type is known.
        let fields = structure.fields.compactMap { field in
            field.type.map { Field(name: field.name, kind: field.kind, type: $0) }
        }

        // A field whose type isn't known is left out, so the struct has fewer fields than it declares.
        guard fields.count == structure.fields.count else {
            return nil
        }
        return StructType(name: structure.id.name, fields: fields, cases: structure.cases)
    }
}
