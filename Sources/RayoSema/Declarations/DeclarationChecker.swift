import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Declares the functions of a module whose types are laid out: its own, the C functions it names, and the
/// initializers, cases and members of its types, those that its extensions add included. Reports each declaration that
/// can't stand.
struct DeclarationChecker: ~Copyable {
    /// A body that declares members of a type.
    private enum MemberBody {
        /// The body of a struct or an enum, whose ID is nil where the type can't be laid out.
        case declaration(StructID?)
        /// The body of an extension of the type, which is nil where the extension names none that takes members.
        case `extension`(of: RayoType?)

        /// The type that the members belong to, or nil where there is none to declare them in.
        var type: RayoType? {
            switch self {
            case .declaration(let id):
                id.map { .named(.structure($0)) }
            case .extension(let type):
                type
            }
        }
    }

    private let errors: ErrorList
    private let topLevel: TopLevelDeclarations
    private let allowsEntryPoint: Bool
    /// The ID of the module's first function.
    private let firstFunction: Int
    /// The C functions that the prelude declares, by name.
    private let preludeCFunctions: [String: CFunction]
    /// The ID of the type that each of the declarations the target keeps declares, in their order.
    private let typeIDs: [TypeID?]
    /// The module's declaration of each struct and enum, which only an error that points to a part of one reads.
    private lazy var typeDeclarations = Self.typeDeclarations(among: topLevel.kept, withIDs: typeIDs)

    /// What the module's names stand for, as far as its functions are declared.
    private(set) var declarations: Declarations
    /// The functions declared so far, in the order of their IDs, from `firstFunction` on.
    private(set) var functions: [DeclaredFunction] = []
    /// The functions a call reaches by their names, in the order the module declares them.
    private(set) var calledByName: [FunctionID] = []
    /// The module's first `main`.
    private(set) var main: FunctionID?
    /// The C functions declared so far, by name, each of which is a C symbol.
    private(set) var cFunctions: [String: CFunction] = [:]

    /// Declares every function of the module whose types are `types`, which are laid out before any function is
    /// declared, since a signature's types must be. The module sees `prelude`, whose functions its own are numbered
    /// after.
    init(
        declaring types: borrowing DeclaredTypes,
        beside prelude: borrowing ExportedDeclarations,
        as kind: borrowing ProductKind?,
    ) {
        // Go on from the module's types.
        errors = types.errors
        topLevel = types.topLevel
        declarations = Declarations(resolver: types.resolver, seeing: prelude)
        allowsEntryPoint = copy kind != .library
        firstFunction = prelude.nextFunctionIndex
        preludeCFunctions = prelude.cFunctions
        typeIDs = types.ids

        // A function that failed is declared before any other, so every use of its name finds it.
        declareFailedFunctions()
        declareFailedMembers(of: types.extensions.failed)

        // Declare the functions, the initializers and cases of the types first. An extension adds to what its type
        // declares, wherever the source writes the two.
        declarePrimaryInitializers(of: types.ids, in: types.types.table)
        declareFunctions(withTypeIDs: types.ids)
        for added in types.extensions.kept {
            declareMembers(added.members, in: .extension(of: added.type.openType))
        }
        declareFailedMembers(of: types.extensions.kept.filter { $0.type.openType == nil })
    }

    /// The declaration of each struct and enum among `declarations`, whose IDs `ids` gives in the same order.
    private static func typeDeclarations(
        among declarations: borrowing [Declaration],
        withIDs ids: borrowing [TypeID?],
    ) -> [StructID: Declaration] {
        var byID: [StructID: Declaration] = [:]
        for case (let declaration, .structure(let id)?) in zip(copy declarations, copy ids) {
            byID[id] = declaration
        }
        return byID
    }

    /// The ID the next function the module declares takes.
    private var nextID: FunctionID {
        FunctionID(index: firstFunction + functions.count)
    }

    /// Declares the name of each function that failed to parse, and of any function of a `static if` that failed. A
    /// type that failed is declared with the other types' names.
    private mutating func declareFailedFunctions() {
        // A function named `_` is reported, and declares no name.
        for declaration in topLevel.kept {
            guard case .failed(let failed) = declaration.kind, !declaration.declaresType else {
                continue
            }
            for name in namesDeclared(by: failed) {
                declarations.declareFailedFunction(named: name)
            }
        }

        // The error of a `static if` that failed was reported at its condition or where it failed to parse.
        for declaration in topLevel.unresolved where !declaration.declaresType {
            for name in declaration.names {
                declarations.declareFailedFunction(named: name)
            }
        }
    }

    /// The names that `failed` declares. Reports the name `_` of a function, which declares nothing. A field may have
    /// it, where its own error is the only one.
    private func namesDeclared(by failed: borrowing FailedDecl) -> [String] {
        let isPart = failed.kind == .misplacedFields || failed.kind == .misplacedCases
        return failed.identifiers
            .filter { isPart || errors.isNaming($0.text, at: $0.location) }
            .map(\.text)
    }

    /// Declares the names of the members of each of `extensions`, each of which failed, or names no type that takes
    /// members, so that the uses of a member report nothing more.
    private mutating func declareFailedMembers(of extensions: borrowing [Extension]) {
        for added in copy extensions {
            let names = added.members.flatMap(\.memberNames)
            switch added.type {
            case .open(let type),
                .closed(let type):
                for name in names {
                    declarations.declareFailedMember(named: name, of: type)
                }
            // The members might be of any type.
            case .unknown:
                for name in names {
                    declarations.declareFailedMemberOfUnknownType(named: name)
                }
            // The uses of the type's values report nothing, whatever they name.
            case .failed:
                continue
            }
        }
    }

    /// Declares the primary initializer of each struct among `ids` that can be laid out, whose fields `types` gives.
    /// A struct that can't be laid out has none, since no call reaches it.
    private mutating func declarePrimaryInitializers(
        of ids: borrowing [TypeID?],
        in types: borrowing TypeTable,
    ) {
        for case .structure(let id)? in copy ids where !declarations.types.hasFailed(id) {
            // An enum has its cases in place of an initializer.
            let structure: StructType
            switch types[id] {
            case .structure(let type):
                structure = type
            case .enumeration(let enumeration):
                declareCases(enumeration.cases, of: id)
                continue
            }

            // The initializer takes each field's value, owned and labeled by its name.
            let initializer = nextID
            let parameters = structure.fields.map { field in
                Parameter(
                    FunctionParameter(label: field.label, convention: .owned, type: field.type),
                    of: .function,
                    lentTemporary: .unsupported,
                )
            }

            // Declare it as a function that makes the struct, under the struct's name.
            let signature = Signature(
                ownName: id.name,
                target: .callee(.function(initializer)),
                parameters: parameters,
                result: .type(.named(.structure(id))),
                namespace: .primaryInitializer(of: id),
            )
            functions.append(DeclaredFunction(signature: signature, kind: .primaryInitializer(id)))
            declarations.declarePrimaryInitializer(signature, of: id)
        }
    }

    /// Declares each of `cases` as a static function of the enum `owner`.
    private mutating func declareCases(_ cases: borrowing [EnumCase], of owner: borrowing StructID) {
        // Each case is a static member of its enum.
        let id = copy owner
        let namespace = FunctionNamespace.staticMembers(of: .named(.structure(id)))
        for (tag, item) in cases.enumerated() {
            // A case takes ownership of each value of its payload.
            let parameters = item.payload.map { value in
                let part = FunctionParameter(label: value.label, convention: .owned, type: value.type)
                return Parameter(part, of: .function, lentTemporary: .unsupported)
            }

            // Declare the case as a static function of the enum that makes a value of it.
            let signature = Signature(
                ownName: item.name,
                target: .callee(.function(nextID)),
                parameters: parameters,
                result: .type(.named(.structure(id))),
                namespace: namespace,
            )
            functions.append(DeclaredFunction(signature: signature, kind: .enumCase(id, tag: tag)))
            declarations.declare(CaseMember(index: tag, declared: item, signature: signature), of: id)
        }
    }

    /// Declares the module's functions in source order, and the static functions and methods of each struct among them
    /// that has an ID in `typeIDs`, which follows `topLevel.kept`.
    private mutating func declareFunctions(withTypeIDs typeIDs: borrowing [TypeID?]) {
        for (declaration, typeID) in zip(topLevel.kept, typeIDs) {
            switch declaration.kind {
            case .function(let function):
                // A modifier that only a member takes is reported.
                reportModifiers(of: function)

                // A C function is declared as the symbol it names.
                if case .external(let language) = function.implementation {
                    declareExternal(function, language: language)
                    continue
                }

                // Declare any other function. The program starts at the first `main`, which takes no parameters.
                guard let id = declareWritten(function, in: .module), allowsEntryPoint, function.name == "main" else {
                    continue
                }
                if let first = function.parameters.first {
                    errors.report(.mainTakesParameters, at: first.location)
                }
                main = main ?? id
            case .structure,
                .enumeration:
                // A type that can't be laid out has no value to call a method on, so it declares no member.
                guard case .structure(let id)? = typeID, !declarations.types.hasFailed(id) else {
                    declareMembers(declaration.members, in: .declaration(nil))
                    continue
                }
                declareMembers(declaration.members, in: .declaration(id))
                declareFailedCases(of: declaration, in: .named(.structure(id)))
            case .initializer(let initializer):
                errors.report(.initOutsideType, at: initializer.keyword)
            case .deinitializer(let deinitializer):
                errors.report(.deinitOutsideType, at: deinitializer.keyword)
            // An extension's members are declared once those in the types' bodies are.
            case .extension,
                .failed,
                .failedExtension:
                continue
            }
        }
    }

    /// Declares `members`, the static functions, methods, initializers and `deinit` in `body`, and the names of those
    /// that fail there, as members of the body's type. Reports each member of a kind that the body can't hold, also
    /// where it has no type to declare members of.
    private mutating func declareMembers(_ members: borrowing [Declaration], in body: borrowing MemberBody) {
        // Declare each member by its kind.
        let type = body.type
        var firstDeinit: DeinitDecl?
        for member in copy members {
            switch member.kind {
            // A function needs a Rayo body.
            case .function(let function):
                guard case .body = function.implementation else {
                    refuseMember(member, of: type)
                    continue
                }
                if let type {
                    _ = declareWritten(function, in: namespace(of: function, in: type))
                }

            // A type may have several initializers.
            case .initializer(let initializer):
                if let type {
                    declareInitializer(initializer, of: type)
                }

            // A type has one `deinit` at most, in its own body.
            case .deinitializer(let deinitializer):
                switch body {
                case .declaration(let id):
                    declareDeinit(deinitializer, following: firstDeinit, in: id)
                    firstDeinit = firstDeinit ?? deinitializer
                case .extension:
                    errors.report(.deinitInExtension, at: deinitializer.keyword)
                }

            // A type can't be declared inside another.
            case .structure,
                .enumeration:
                refuseMember(member, of: type)

            // Nor can an extension, which has no name to declare. One that failed to parse was reported there.
            case .extension(let parsed):
                errors.report(.unsupportedMember, at: parsed.keyword)
            case .failedExtension:
                continue

            // A member that failed to parse was reported there, and only its name is declared.
            case .failed(let failed):
                if let type {
                    declareFailedMember(failed, in: body, of: type)
                }
            }
        }
    }

    /// Declares the names of `failed`, a member that failed to parse in `body`, as members of `type`.
    private mutating func declareFailedMember(
        _ failed: borrowing FailedDecl,
        in body: borrowing MemberBody,
        of type: borrowing RayoType,
    ) {
        // Declare each name that the member has.
        for name in namesDeclared(by: failed) {
            declarations.declareFailedMember(named: name, of: copy type)
        }

        // An initializer has none of its own. A struct's primary one would take the value of a field in its own body.
        let hidesInitializer = switch (failed.kind, copy body) {
        case (.initializer, _):
            true
        case (.misplacedFields, .declaration):
            declarations.primaryInitializer(of: type) != nil
        default:
            false
        }
        if hidesInitializer {
            declarations.declareFailedMember(named: TypeMember.initializerName, of: copy type)
        }
    }

    /// Declares the names of the cases of `declaration`, which declares `type`, that failed to parse, which were
    /// reported there. A struct has none.
    private mutating func declareFailedCases(of declaration: borrowing Declaration, in type: borrowing RayoType) {
        guard case .enumeration(let enumeration) = declaration.kind else {
            return
        }
        for identifier in enumeration.failedCases.compactMap(\.self) {
            declareFailedMember(identifier, of: type)
        }
    }

    /// Declares `initializer` among the initializers of `type`. Reports one that takes the same arguments as another,
    /// one that the compiler gives the type included, since no call could tell the two apart, and one of a type too
    /// large for the stack, where the value it makes lies.
    private mutating func declareInitializer(_ initializer: borrowing InitDecl, of type: borrowing RayoType) {
        // The value that its body makes lies on the stack.
        let type = copy type
        let fits = declarations.fitsOnStack(type, at: initializer.keyword, reporting: errors)

        // Declare it as a function that gives a value of the type. Only a struct has a primary one to delegate to.
        let maker: SelfMaker = declarations.primaryInitializer(of: type) == nil ? .assignment : .delegation
        let signature = Signature(
            ownName: TypeMember.initializerName,
            target: .callee(.function(nextID)),
            parameters: initializer.parameters.map { parameter(from: $0, insideBodyOf: type) },
            result: fits ? .type(type) : .tooLargeForStack(type),
            namespace: .initializers(of: type, makingSelfBy: maker),
        )
        functions.append(DeclaredFunction(signature: signature, kind: .initializer(copy initializer)))

        // Report one that takes the arguments of another.
        guard let clash = declarations.declareInitializer(signature, of: type) else {
            return
        }
        let code: ErrorCode = if case .primaryInitializer = clash.namespace {
            .initTakesPrimaryArguments(signature: "\(signature)", primary: "\(clash)")
        } else {
            .functionDeclaredTwice(signature: "\(signature)")
        }
        errors.report(code, at: initializer.keyword, notes: notes(pointingTo: clash))
    }

    /// The note that points to the declaration of `first`, a member that a later one can't be declared beside, or none
    /// where the module's source doesn't declare it: one of the prelude's, or a number type's conversion.
    private mutating func notes(pointingTo first: borrowing Signature) -> [Diagnostic.Note] {
        // The prelude's functions have the IDs before the module's own.
        guard case .callee(.function(let id)) = first.target, id.index >= firstFunction else {
            return []
        }

        // A struct's header declares its primary initializer.
        let kind = functions[id.index - firstFunction].kind
        return switch kind {
        case .enumCase(let owner, _):
            notes(pointingToPart: first.ownName, of: .named(.structure(owner)))
        case .primaryInitializer(let owner):
            notes(pointingTo: typeDeclarations[owner]?.identifier?.location)
        case .function,
            .initializer,
            .deinitializer:
            notes(pointingTo: kind.writtenBody?.nameRange)
        }
    }

    /// The note that points to the field or the case called `name` of `type`, or none where another module declares the
    /// type.
    private mutating func notes(
        pointingToPart name: borrowing String,
        of type: borrowing RayoType,
    ) -> [Diagnostic.Note] {
        // Find the type's declaration.
        guard case .named(.structure(let id)) = copy type, let declaration = typeDeclarations[id] else {
            return []
        }

        // Find the part among those that it writes.
        let parts: [Identifier] = switch declaration.kind {
        case .structure(let structure):
            structure.fields.map(\.identifier)
        case .enumeration(let enumeration):
            enumeration.cases.map(\.identifier)
        case .function,
            .initializer,
            .deinitializer,
            .extension,
            .failed,
            .failedExtension:
            []
        }
        return notes(pointingTo: parts.first { [name = copy name] in $0.text == name }?.location)
    }

    /// The note that points to a first declaration at `range`, or none where there is no range.
    private func notes(pointingTo range: borrowing SourceLocation?) -> [Diagnostic.Note] {
        (copy range).map { [Diagnostic.Note(.firstDeclaration, at: $0)] } ?? []
    }

    /// Declares `deinitializer` as the `deinit` of the struct `id`, where it has an ID. Reports one that follows
    /// another, `first`, whose body is still checked for its own errors.
    private mutating func declareDeinit(
        _ deinitializer: borrowing DeinitDecl,
        following first: borrowing DeinitDecl?,
        in id: borrowing StructID?,
    ) {
        // A type that can't be laid out has no value to destroy.
        guard let id = copy id else {
            return
        }

        // Point to the first one.
        if let first = copy first {
            let note = Diagnostic.Note(.firstDeclaration, at: first.keyword)
            errors.report(.deinitDeclaredTwice(type: id.name), at: deinitializer.keyword, notes: [note])
        }

        // Declare it as a function that takes the value being destroyed, which no call reaches.
        let signature = Signature(
            ownName: Keyword.deinit.rawValue,
            target: .callee(.function(nextID)),
            parameters: [],
            result: .type(.void),
            namespace: .deinitializer(of: id),
        )
        functions.append(DeclaredFunction(signature: signature, kind: .deinitializer(copy deinitializer)))
    }

    /// Reports `member`, of a kind that a type's body can't hold, at its name, and declares the name as failed in
    /// `type`, where there is one, so its uses report nothing more.
    private mutating func refuseMember(_ member: borrowing Declaration, of type: borrowing RayoType?) {
        // Report the member at its name.
        guard let identifier = member.identifier else {
            return
        }
        errors.report(.unsupportedMember, at: identifier.location)

        // Declare its name.
        if let type = copy type {
            declarations.declareFailedMember(named: identifier.text, of: type)
        }
    }

    /// Declares `identifier` as the name of a member that failed to parse in a body of `type`,
    /// so its uses report nothing more. Reports the name `_`, which declares nothing.
    private mutating func declareFailedMember(_ identifier: borrowing Identifier, of type: borrowing RayoType) {
        guard errors.isNaming(identifier.text, at: identifier.location) else {
            return
        }
        declarations.declareFailedMember(named: identifier.text, of: copy type)
    }

    /// Reports member modifiers on top-level functions.
    private func reportModifiers(of function: borrowing FuncDecl) {
        for modifier in function.modifiers {
            switch modifier.kind {
            case .extern:
                continue
            case .static:
                errors.report(.staticOutsideType, at: modifier.location)
            case .mutating,
                .consuming:
                let code = ErrorCode.methodModifierOutsideType(modifier: modifier.kind.rawValue)
                errors.report(code, at: modifier.location)
            }
        }
    }

    /// The namespace of `member`, a function in a body of `type`: its static functions for a `static func`,
    /// and otherwise its methods, taking `self` as `mutating` or `consuming` says, and borrowed where neither is
    /// written. Reports a modifier that can't join one before it, which is left out.
    private func namespace(of member: borrowing FuncDecl, in type: borrowing RayoType) -> FunctionNamespace {
        // Each namespace keeps the type, so take a copy of the borrowed one.
        let type = copy type

        // A function without a modifier is a method that borrows `self`.
        var namespace = FunctionNamespace.methods(of: type, receiver: .borrowed)

        // The first modifier says which namespace it is, and any after it is reported.
        var first: FuncModifier?
        for modifier in member.modifiers {
            // Report a modifier after the first, which it can't join.
            if let first {
                errors.report(
                    .conflictingModifiers(first: first.kind.rawValue, second: modifier.kind.rawValue),
                    at: modifier.location,
                )
                continue
            }

            // Take the namespace that the first one says.
            first = modifier
            namespace = switch modifier.kind {
            case .static:
                .staticMembers(of: type)
            case .mutating:
                .methods(of: type, receiver: .mutable)
            case .consuming:
                .methods(of: type, receiver: .owned)
            case .extern:
                preconditionFailure("External functions are excluded before declaring members")
            }
        }
        return namespace
    }

    /// Declares `function` in `namespace`, and returns its ID where calls can reach it by its name.
    private mutating func declareWritten(
        _ function: consuming FuncDecl,
        in namespace: consuming FunctionNamespace,
    ) -> FunctionID? {
        // Give the function its ID and its signature, and add it to the checker's functions.
        let id = nextID
        let owner = namespace.owner
        let parameters = function.parameters.map { parameter(from: $0, insideBodyOf: owner) }
        let signature = Signature(
            ownName: function.name,
            target: .callee(.function(id)),
            parameters: parameters,
            result: declaredResult(of: function, id, insideBodyOf: owner),
            namespace: copy namespace,
        )
        functions.append(DeclaredFunction(signature: signature, kind: .function(copy function)))

        // A function named `_` is reported, and no call reaches it.
        guard errors.isNaming(function.name, at: function.identifier.location) else {
            return nil
        }

        // Declare its name where calls look for it.
        return switch namespace {
        case .module:
            declare(signature, at: function.identifier.location) ? id : nil
        case .staticMembers(let owner):
            declareStatic(signature, named: function.name, of: owner, at: function.identifier.location) ? id : nil
        case .methods(let owner, _):
            declareMethod(signature, named: function.name, of: owner, at: function.identifier.location) ? id : nil
        case .primaryInitializer,
            .initializers,
            .deinitializer:
            preconditionFailure("the source writes no name for an initializer or a 'deinit'")
        }
    }

    /// Declares the method `signature` describes as `name` among those of `type`, and returns whether calls can
    /// reach it. One that takes the same arguments as an earlier one is reported at `nameRange`, and so is one whose
    /// name a field of the type has.
    private mutating func declareMethod(
        _ signature: borrowing Signature,
        named name: borrowing String,
        of type: borrowing RayoType,
        at nameRange: borrowing SourceLocation,
    ) -> Bool {
        // Report a name that a field has, which a use couldn't tell from the method's.
        if case .field? = declarations.instanceMember(named: name, of: copy type, for: .ordinary) {
            let typeName = declarations.typeName(of: type)
            let notes = notes(pointingToPart: name, of: type)
            errors.report(.fieldAndMethodShareName(name: copy name, type: typeName), at: copy nameRange, notes: notes)
        }

        // Two methods that differ only in how they take `self` are reported naming both, as each declares it.
        guard let clash = declarations.declareMethod(copy signature, named: name, of: copy type) else {
            return true
        }
        let code: ErrorCode = if clash.namespace == signature.namespace {
            .functionDeclaredTwice(signature: "\(signature)")
        } else {
            .methodsDifferOnlyInSelf(first: Self.spelling(ofMethod: clash), second: Self.spelling(ofMethod: signature))
        }
        errors.report(code, at: copy nameRange, notes: notes(pointingTo: clash))
        return false
    }

    /// The method `signature` declares, as its declaration writes it, such as `mutating takeHit(_: Int)`.
    private static func spelling(ofMethod signature: borrowing Signature) -> String {
        // Find the word that says how the method takes `self`, if it needs one.
        let modifier = switch signature.namespace.receiver {
        case .mutable?:
            "mutating "
        case .owned?:
            "consuming "
        case .borrowed?,
            nil:
            ""
        }

        // Write it before the signature.
        return modifier + "\(signature)"
    }

    /// Declares the static function `signature` describes as `name` among those of `type`, and returns whether
    /// calls can reach it. One that takes the same arguments as an earlier one is reported at `nameRange`, since no
    /// call could tell the two apart.
    private mutating func declareStatic(
        _ signature: borrowing Signature,
        named name: borrowing String,
        of type: borrowing RayoType,
        at nameRange: borrowing SourceLocation,
    ) -> Bool {
        // Add it to the type's static functions, unless one there takes the same arguments.
        guard let clash = declarations.declareStatic(copy signature, named: name, of: copy type) else {
            return true
        }

        // Report one that isn't added.
        let code = ErrorCode.functionDeclaredTwice(signature: "\(signature)")
        errors.report(code, at: copy nameRange, notes: notes(pointingTo: clash))
        return false
    }

    /// Declares `function`, a C function that only `unsafe` code calls. Reports the name `_`, a language other than C,
    /// a parameter or a result that C can't pass, a C function whose name another has, since both would be one C
    /// symbol, and one that the prelude declares with other types, since a C symbol takes one set of them.
    private mutating func declareExternal(_ function: borrowing FuncDecl, language: borrowing Identifier) {
        // A function named `_` is reported, and declares no name.
        let isNamed = errors.isNaming(function.name, at: function.identifier.location)

        // C is the one language whose functions Rayo calls. A function in another fails, so it takes no C symbol,
        // and its uses report nothing more.
        guard language.text == "c" else {
            let code = ErrorCode.unknownExternLanguage(language: language.text)
            errors.report(code, at: language.location)
            if isNamed {
                declarations.declareFailedFunction(named: function.name)
            }
            return
        }

        // Give the function its ID and its signature, and add it to the checker's functions.
        let id = nextID
        let parameters = function.parameters.map { cParameter(from: $0) }
        let signature = Signature(
            ownName: function.name,
            target: .callee(.function(id)),
            parameters: parameters,
            result: cResult(of: function),
            isUnsafe: true,
        )
        functions.append(DeclaredFunction(signature: signature, kind: .function(copy function)))

        // A C function named `_` fails, since it names no C symbol.
        guard isNamed else {
            declarations.reject(signature)
            return
        }

        // A C function whose name another has already is reported, and fails, so the checked program declares each
        // symbol once.
        guard cFunctions[function.name] == nil else {
            errors.report(.cSymbolDeclaredTwice(name: function.name), at: function.identifier.location)
            declarations.reject(signature)
            return
        }

        // Record it by its C symbol, and declare its name for calls.
        cFunctions[function.name] = CFunction(id: id, signature: signature, declaration: copy function)
        _ = declare(signature, at: function.identifier.location)

        // One whose types the prelude's of the symbol doesn't share is reported, and fails.
        if let other = preludeCFunctions[function.name], !signature.agreesOnCTypes(with: other.signature) {
            let code = ErrorCode.cSymbolDeclaredByPrelude(name: function.name, declaration: other.spelling)
            errors.report(code, at: function.identifier.location)
            declarations.reject(signature)
        }
    }

    /// Declares the function `signature` describes, whose name the source writes at `nameRange`, and returns whether it
    /// is the first of its name to take its arguments. Reports one that isn't, and one whose name belongs to a type.
    private mutating func declare(_ signature: borrowing Signature, at nameRange: borrowing SourceLocation) -> Bool {
        // Declare the function, and report a name or a signature that is taken.
        let isDeclared = declarations.declare(signature)
        if declarations.kind(of: signature.name) == .type {
            // A function whose name belongs to a type is reported at each declaration, whatever its parameters.
            errors.report(.alreadyDeclared(name: signature.name), at: copy nameRange)
        } else if !isDeclared {
            // A function with the name, labels and parameter types of one before it is reported, since no call
            // could reach it.
            errors.report(.functionDeclaredTwice(signature: "\(signature)"), at: copy nameRange)
        }

        // Record a function written in the source that calls reach by its name.
        if isDeclared, case .callee(.function(let id)) = signature.target {
            calledByName.append(id)
        }
        return isDeclared
    }

    /// Makes the signature's parameter from the one the declaration writes: a `&T` parameter borrows its argument,
    /// a `mutable &T` one borrows it for change, and a `T` one owns it. Reports what rayoc doesn't support in it: a
    /// default value, and the type Void, which leaves the parameter without a type, so that its calls report nothing
    /// more.
    private func parameter(from parameter: borrowing Param, insideBodyOf owner: borrowing RayoType?) -> Parameter {
        // A default value is reported, since every call writes every argument.
        if let defaultValue = parameter.defaultValue {
            errors.report(.defaultArgument, at: defaultValue.location)
        }

        // Resolve the type the parameter is written with, and the convention its reference, or the lack of one, says.
        let convention: ParameterConvention = switch parameter.convention {
        case nil:
            .owned
        case .borrowed:
            .borrowed
        case .mutable:
            .mutable
        }
        var type = declarations.resolve(parameter.type, insideBodyOf: owner, reporting: errors)

        // A parameter of type Void is reported and keeps no type, since no local holds a Void value.
        if type == .void {
            let code = ErrorCode.voidParameter(name: parameter.name, type: declarations.typeName(of: .void))
            errors.report(code, at: parameter.type.location)
            type = nil
        }

        // So is one too large for the stack, where the call's argument lies.
        if let resolved = type, !declarations.fitsOnStack(resolved, at: parameter.type.location, reporting: errors) {
            type = nil
        }

        // Only a built-in is lent a temporary.
        return Parameter(
            label: parameter.label,
            convention: convention,
            type: type,
            spelledType: parameter.spelledType,
            lentTemporary: .unsupported,
            kind: .function,
        )
    }

    /// Makes the signature's parameter from one that a C function's declaration writes, as a Rayo function's is made.
    /// A reference, or a type that C can't pass, is reported, and leaves the parameter without a type.
    private func cParameter(from written: borrowing Param) -> Parameter {
        // A parameter left without a type was reported.
        var parameter = parameter(from: written, insideBodyOf: nil)
        guard let type = parameter.type else {
            return parameter
        }

        // A reference is named as the source writes it, and any other type by its name.
        if parameter.convention != .owned {
            errors.report(.unsupportedCType(type: .named(written.spelledType)), at: written.location)
            parameter.type = nil
        } else if !type.passesToC {
            errors.report(.unsupportedCType(type: declarations.typeName(of: type)), at: written.type.location)
            parameter.type = nil
        }
        return parameter
    }

    /// The result type that the C function `function` declares: Void where none is written. A type that C can't
    /// return is reported, and fails the declaration.
    private func cResult(of function: borrowing FuncDecl) -> DeclaredResult {
        // A function without a written result returns nothing.
        guard let written = function.result else {
            return .type(.void)
        }

        // A written type that names no type was reported where it is written.
        guard let type = declarations.resolve(written, insideBodyOf: nil, reporting: errors) else {
            return .failed
        }

        // Report a type that C can't return.
        guard type == .void || type.passesToC else {
            errors.report(.unsupportedCType(type: declarations.typeName(of: type)), at: written.location)
            return .failed
        }
        return .type(type)
    }

    /// The result type that `function`, which is `id`, declares in the body of the struct `owner` where there is one,
    /// or `.givenByBody` where its body gives it.
    private func declaredResult(
        of function: borrowing FuncDecl,
        _ id: consuming FunctionID,
        insideBodyOf owner: borrowing RayoType?,
    ) -> DeclaredResult {
        // Only a function outside every type can be the program's entry point.
        let isMain = allowsEntryPoint && copy owner == nil && function.name == "main"

        // An implicit return determines the result type of a function without a written result.
        guard let written = function.result else {
            guard !isMain, case .body(let body) = function.implementation,
                  body.expressionGivingResultType != nil else {
                return .type(.void)
            }
            return .givenByBody(id)
        }

        // A written type that names no type was reported where it is written.
        guard let type = declarations.resolve(written, insideBodyOf: owner, reporting: errors) else {
            return .failed
        }

        // A `main` that returns a value is reported.
        if isMain && type != .void {
            errors.report(.mainReturnsNonVoid(type: declarations.typeName(of: .void)), at: written.location)
            return .failed
        }

        // A result lies on the stack of the function that calls it, so one too large for it is reported.
        guard declarations.fitsOnStack(type, at: written.location, reporting: errors) else {
            return .tooLargeForStack(type)
        }
        return .type(type)
    }
}

private extension Declaration {
    /// The names that a use reaches the member by, also one that failed to parse, or none where it has no name. An
    /// initializer goes by its keyword.
    var memberNames: [String] {
        switch kind {
        case .initializer:
            [TypeMember.initializerName]
        case .failed(let failed) where failed.kind == .initializer:
            [TypeMember.initializerName]
        default:
            names
        }
    }
}
