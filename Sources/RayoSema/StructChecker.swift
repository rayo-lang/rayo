import RayoCheckedProgram
import RayoDiagnostics
import RayoSyntax

/// Checks a file's structs, whose names are declared already: that their fields have names of their own and types
/// that hold values, that none contains itself, and that their bodies declare only static functions, the one kind of
/// member rayoc supports.
/// It declares the table of the structs that can be laid out, with their fields.
struct StructChecker {
    /// A struct whose declaration took its name, with what checking each of its fields found, in declaration order.
    private struct DeclaredStruct {
        var id: StructID
        var declaration: StructDecl
        var fields: [CheckedField]
    }

    /// What checking a field's declaration found.
    private struct CheckedField {
        /// The type, or nil where it isn't known.
        var type: RayoType?
        /// Whether the name is neither `_` nor another field's.
        var hasOwnName: Bool
    }

    let errors: ErrorList

    /// Checks the fields and members of each struct among `topLevel`, the file's top-level declarations, declares the
    /// table of the types they make, and returns it. `ids` gives the ID of the type each of them declares, nil for a
    /// struct whose name couldn't be declared. A struct that can't be laid out is declared as such, and makes no type.
    func declare(_ topLevel: [Declaration], withIDs ids: [TypeID?], in declarations: inout Declarations) -> TypeTable {
        let declared = checkStructs(of: topLevel, withIDs: ids, in: declarations)

        // Only once every struct's fields are known can the structs that fail be told, and only once those are left
        // out can the others be laid out, to tell those too large to lie in memory.
        let failed = failedStructs(among: declared)
        let tooLarge = tooLargeStructs(among: declared, besides: failed)
        let unlaidOut = failed.union(tooLarge)
        for id in unlaidOut { declarations.types.declareUnlaidOut(.structure(id)) }
        let table = types(of: declared, besides: unlaidOut)
        declarations.types.declare(table)
        return table
    }

    /// Checks every struct's fields and members, and returns each struct that has an ID, with what checking its
    /// fields found. `ids` follows the order of `topLevel`.
    private func checkStructs(
        of topLevel: [Declaration], withIDs ids: [TypeID?], in declarations: Declarations,
    ) -> [DeclaredStruct] {
        var declared: [DeclaredStruct] = []
        for (declaration, id) in zip(topLevel, ids) {
            guard case .structure(let declaration) = declaration else { continue }
            let structID: StructID? = if case .structure(let structID)? = id { structID } else { nil }
            let fields = checkFields(of: declaration, declaredIn: structID, in: declarations)
            reportMembers(of: declaration)
            // A struct with no ID has its fields checked and its members reported, and is declared no further.
            guard let id = structID else { continue }
            // IDs number the structs that have them in order, so each struct lies at its ID's index.
            precondition(id.index == declared.count, "a declared struct lies at its ID's index")
            declared.append(DeclaredStruct(id: id, declaration: declaration, fields: fields))
        }
        return declared
    }

    /// Checks the fields of one struct, `id` where it has an ID, and returns what checking each found.
    private func checkFields(of declaration: StructDecl, declaredIn id: StructID?,
                             in declarations: Declarations) -> [CheckedField] {
        var names: Set<String> = []
        var fields: [CheckedField] = []
        for field in declaration.fields {
            let hasOwnName = checkName(of: field, besides: &names)
            reportDefault(of: field)
            let type = checkType(of: field, declaredIn: id, in: declarations)
            fields.append(CheckedField(type: type, hasOwnName: hasOwnName))
        }
        return fields
    }

    /// Reports each member that `declaration`'s body declares, at its name, but its static functions, since rayoc
    /// supports no other member of a struct.
    private func reportMembers(of declaration: StructDecl) {
        for member in declaration.members {
            // A member that failed to parse was reported already.
            if case .failed = member { continue }
            if case .function(let function) = member, function.isStatic { continue }
            if let nameRange = member.nameRange { errors.report(.unsupportedMember, at: nameRange) }
        }
    }

    /// Reports `field`'s default value, if it has one, since rayoc doesn't support a field's default.
    private func reportDefault(of field: FieldDecl) {
        // A field's default is reported where it is written.
        if let defaultValue = field.defaultValue { errors.report(.fieldDefault, at: defaultValue.range) }
    }

    /// Whether `field`'s name is neither `_` nor one of `names`, the names of the fields before it, reporting it
    /// when it is. Adds the name to `names`.
    private func checkName(of field: FieldDecl, besides names: inout Set<String>) -> Bool {
        // A field named `_` is reported, and its name is checked no further.
        guard errors.isNaming(field.name, at: field.nameRange) else { return false }
        // A field before it has the name already.
        guard names.insert(field.name).inserted else {
            errors.report(.alreadyDeclared(name: field.name), at: field.nameRange)
            return false
        }
        return true
    }

    /// Checks `field`'s type, written in the header of the struct `id` where it has an ID, and returns it, nil where it
    /// isn't known. Reports a field with neither a type nor a default value, and one whose type holds no value.
    private func checkType(of field: FieldDecl, declaredIn id: StructID?, in declarations: Declarations)
        -> RayoType? {
        // A field that writes no type has none to check.
        guard let written = field.type else {
            // A field with no default value needs its type written; one with a default, which is reported apart,
            // would take its type from the default.
            if field.defaultValue == nil {
                errors.report(.missingFieldType(name: field.name), at: field.nameRange)
            }
            return nil
        }

        // Resolve the written type, which must hold a value.
        let type = declarations.resolve(written, insideBodyOf: id, reporting: errors)
        // A field of type Void would hold no value.
        guard type != .void else {
            errors.report(.voidField(name: field.name, type: declarations.typeName(of: .void)), at: written.range)
            return nil
        }
        return type
    }

    /// The IDs of the structs among `structs`, which are indexed by `StructID`, that can't be laid out: each with a
    /// field whose type isn't known or that has no name of its own, each that contains itself through its fields at
    /// any depth, which is reported, and each that contains one of those.
    private func failedStructs(among structs: [DeclaredStruct]) -> Set<StructID> {
        // A field that failed was reported where it is written.
        let withFailedFields = structs.filter { $0.fields.contains { $0.type == nil || !$0.hasOwnName } }

        // A struct that contains itself is reported at its name.
        let containingItself = structs.filter { contained(in: $0, among: structs).contains($0.id.index) }
        for structure in containingItself {
            errors.report(.containsItself(name: structure.id.name), at: structure.declaration.nameRange)
        }

        // A struct that contains one that failed fails with it, and reports nothing more.
        let failed = Set((withFailedFields + containingItself).map(\.id.index))
        let containingFailed = structs.filter { !contained(in: $0, among: structs).isDisjoint(with: failed) }
        return Set((withFailedFields + containingItself + containingFailed).map(\.id))
    }

    /// The indices of the structs that `structure`'s fields hold, at any depth, among `structs`, which are indexed
    /// by `StructID`. A field holds a struct as its value, or as the elements of an array, which lie inside it.
    private func contained(in structure: DeclaredStruct, among structs: [DeclaredStruct]) -> Set<Int> {
        var found: Set<Int> = []
        var unvisited = [structure]
        while let next = unvisited.popLast() {
            for field in next.fields {
                guard let type = field.type, case .named(.structure(let id)) = innermostElement(of: type) else {
                    continue
                }
                // A struct found for the first time has its own fields searched in turn.
                if found.insert(id.index).inserted { unvisited.append(structs[id.index]) }
            }
        }
        return found
    }

    /// The IDs of the structs among `structs`, which are indexed by `StructID`, whose sizes in bytes don't fit in an
    /// Int, leaving out those of `failed`, which can't be laid out at all.
    private func tooLargeStructs(among structs: [DeclaredStruct], besides failed: Set<StructID>) -> Set<StructID> {
        let table = types(of: structs, besides: failed)
        let tooLarge = structs.filter { !failed.contains($0.id) && !table.fitsInMemory(.named(.structure($0.id))) }
        for structure in tooLarge { reportTooLarge(structure, laidOutIn: table) }
        return Set(tooLarge.map(\.id))
    }

    /// Reports `structure`, which is too large to lie in memory, as `table` lays it out: at each array field whose
    /// elements fit but whose size doesn't, or at its name where each field fits but not all together. A field too
    /// large because of a struct it holds was reported at that struct.
    private func reportTooLarge(_ structure: DeclaredStruct, laidOutIn table: TypeTable) {
        var everyFieldFits = true
        for (declaration, checked) in zip(structure.declaration.fields, structure.fields) {
            // A struct whose declaration didn't fail knows each field's type.
            guard let type = checked.type, !table.fitsInMemory(type) else { continue }
            everyFieldFits = false
            if case .array = type, table.fitsInMemory(innermostElement(of: type)), let written = declaration.type {
                errors.report(.arrayTooLarge, at: written.range)
            }
        }

        // Fields that each fit can still be too large together.
        if everyFieldFits {
            errors.report(.structTooLarge(name: structure.id.name), at: structure.declaration.nameRange)
        }
    }

    /// The kind of field that `field`'s keyword declares.
    private func kind(of field: FieldDecl) -> Field.Kind {
        switch field.kind {
        case .var: .var
        case .let: .let
        }
    }

    /// The innermost element type of `type`, where it is an array, of arrays at any depth, and otherwise `type`.
    private func innermostElement(of type: RayoType) -> RayoType {
        guard case .array(_, let element) = type else { return type }
        return innermostElement(of: element)
    }

    /// The types `structs` make, which are indexed by `StructID`, with none for those of `failed`.
    private func types(of structs: [DeclaredStruct], besides failed: Set<StructID>) -> TypeTable {
        TypeTable(entries: structs.map { failed.contains($0.id) ? nil : type(of: $0) })
    }

    /// The type `structure` makes, or nil where the type of one of its fields isn't known.
    private func type(of structure: DeclaredStruct) -> StructType? {
        let fields = zip(structure.declaration.fields, structure.fields).compactMap { field, checked in
            checked.type.map { Field(name: field.name, kind: kind(of: field), type: $0) }
        }
        // A field whose type isn't known is left out, so the struct has fewer fields than it declares.
        guard fields.count == structure.fields.count else { return nil }
        return StructType(name: structure.id.name, fields: fields)
    }
}
