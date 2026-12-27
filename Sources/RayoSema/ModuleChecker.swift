import RayoCheckedModule
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Resolves declarations across all files in a module before checking their function bodies.
final class ModuleChecker {
    let errors: ErrorList
    private(set) var declarations: Declarations
    private let module: ParsedModule
    private let allowsEntryPoint: Bool
    /// The machine the module is compiled for, which decides the branch each `static if` takes.
    let target: Target
    /// The module's declarations that the target keeps, and those of each `static if` that failed.
    private let topLevel: TopLevelDeclarations
    /// The ID of the module's first function. The program numbers its modules' functions in one sequence, so a later
    /// module's start after an earlier one's.
    private let firstFunction: Int
    /// The functions the checker declares, in the order of their IDs, from `firstFunction` on.
    private var functions: [DeclaredFunction] = []
    /// The functions a call reaches by their names, in the order the module declares them.
    private var calledByName: [FunctionID] = []
    /// The module's first `main`.
    private(set) var main: FunctionID?
    /// The C functions declared so far, by name, each of which is a C symbol.
    private var cFunctions: [String: CFunction] = [:]
    /// The C functions reported for a C symbol that another C function declares, or for the name `_`, which is no
    /// symbol. They fail, so the checked program declares each symbol once.
    private var rejectedCFunctions: Set<FunctionID> = []

    /// A C function the module declares: its signature, and its declaration as the source writes it.
    private struct CFunction {
        var id: FunctionID
        var signature: Signature
        var declaration: FuncDecl
    }

    /// Check the prelude in isolation, then make its types and functions available to the input module.
    static func checkedModule(
        _ module: consuming ParsedModule,
        beside prelude: consuming ParsedModule,
        for target: borrowing Target,
        as kind: consuming ProductKind? = nil,
    ) -> (module: ModuleChecker, prelude: ModuleChecker) {
        // Lay out the prelude's types first, since the module's fields and signatures may name them.
        let preludeTypes = DeclaredTypes(of: prelude, for: copy target)
        let moduleTypes = DeclaredTypes(of: module, beside: preludeTypes.types, for: copy target)

        // Reserve local function IDs before numbering dependencies.
        let program = ModuleChecker(declaring: moduleTypes, as: kind)

        // Make the prelude visible only after resolving its own declarations in isolation.
        let std = checkedPrelude(declaring: preludeTypes, numberingFunctionsFrom: program.functions.count)
        program.declarePrelude(std.exported)
        program.checkCFunctions(beside: std.cFunctions)

        // Check the bodies, which may call the prelude's functions.
        program.checkBodies()
        return (program, std)
    }

    /// The checker of std's prelude, whose types are `types`, once it has checked every body, numbering its functions
    /// from `firstFunction` on. The prelude sees its own declarations and the built-ins alone.
    private static func checkedPrelude(
        declaring types: consuming DeclaredTypes,
        numberingFunctionsFrom firstFunction: consuming Int,
    ) -> ModuleChecker {
        let prelude = ModuleChecker(declaring: types, numberingFunctionsFrom: firstFunction, as: .library)
        prelude.checkBodies()
        return prelude
    }

    /// Declares every function of the module whose types are `types`, which are laid out before any function is
    /// declared, since a signature's types must be.
    init(
        declaring types: consuming DeclaredTypes,
        numberingFunctionsFrom firstFunction: consuming Int = 0,
        as kind: borrowing ProductKind? = nil,
    ) {
        // Go on from the module's types.
        errors = types.errors
        module = types.module
        target = types.target
        topLevel = types.topLevel
        declarations = Declarations(resolver: types.resolver)
        allowsEntryPoint = copy kind != .library
        self.firstFunction = firstFunction

        // A function that failed is declared before any other, so every use of its name finds it: one that failed to
        // parse, and any function of a `static if` that failed. A type that failed is declared with the other types'
        // names.
        for declaration in topLevel.kept {
            // A function named `_` is reported, and declares no name.
            guard case .failed(let failed) = declaration.kind, !declaration.declaresType,
                  let identifier = failed.identifier,
                  errors.isNaming(identifier.text, at: identifier.location) else {
                continue
            }
            declarations.declareFailedFunction(named: identifier.text)
        }
        for declaration in topLevel.unresolved where !declaration.declaresType {
            if let name = declaration.name {
                declarations.declareFailedFunction(named: name)
            }
        }

        // Declare the functions, the initializers and cases of the types first.
        declarePrimaryInitializers(of: types.ids, in: types.types.table)
        main = declareFunctions(withTypeIDs: types.ids)
    }

    /// The structs and enums of the prelude and the module, in that order.
    var types: TypeTable {
        declarations.types.table
    }

    /// Declares the prelude's functions, which `prelude` gives, where the module's own types and functions leave them
    /// free, and the members of its types.
    private func declarePrelude(_ prelude: borrowing ExportedDeclarations) {
        declarations.declarePrelude(prelude)
    }

    /// Reports each C function of the module whose name the prelude declares, among `preludeCFunctions`, as a C
    /// function with other types. Both are one C symbol, which takes one set of types, so the module's fails, and the
    /// calls of its name report nothing more.
    private func checkCFunctions(beside preludeCFunctions: borrowing [String: CFunction]) {
        for (name, own) in cFunctions {
            // Skip a function that the prelude doesn't declare, or declares with the same types.
            guard let prelude = preludeCFunctions[name],
                  !own.signature.agreesOnCTypes(with: prelude.signature) else {
                continue
            }

            // Report it, and fail the module's declaration.
            let code = ErrorCode.cSymbolDeclaredByPrelude(name: name, declaration: spelling(of: prelude.declaration))
            errors.report(code, at: own.declaration.identifier.location)
            rejectedCFunctions.insert(own.id)
            declarations.declareFailedFunction(named: name)
        }
    }

    /// A C function's declaration as the source writes it, without its parameters' names, such as
    /// `abs(_: CInt) -> CInt`.
    private func spelling(of function: borrowing FuncDecl) -> String {
        // Spell the types as the source does.
        let parameters = function.parameters.map { (label: $0.label, type: $0.spelledType) }
        let result = function.result.map { " -> \($0.spelling)" } ?? ""

        // Join them to the name.
        return FunctionDeclaration.name(function.name, parameters: parameters) + result
    }

    /// Checks the body of each function the module declares.
    private func checkBodies() {
        for index in functions.indices {
            _ = body(of: id(at: index))
        }
    }

    /// What the module gives another that sees it, whose calls can't ask this checker for a result type that a body
    /// gives.
    private var exported: ExportedDeclarations {
        ExportedDeclarations(
            functions: calledByName.compactMap { resolved(function($0).signature) },
            members: declarations.members.mapValues { $0.resolved(by: resolved) },
            primaryInitializers: declarations.primaryInitializers,
        )
    }

    /// `signature`, of a function the module declares, with its result type known, or nil where the function's
    /// declaration failed.
    private func resolved(_ signature: consuming Signature) -> Signature? {
        // A function that failed has no result type a call could use.
        guard !signature.hasFailed, case .callee(.function(let id)) = signature.target,
              let result = body(of: id).result else {
            return nil
        }

        // Give the type its body gives where none is written.
        var resolved = signature
        resolved.result = .type(result)
        return resolved
    }

    /// Each function of the module, in the order of its ID: its declaration, nil where it failed, and its body, nil
    /// where it has none or it is tainted. Only once every body is checked is each one's taint known.
    var checkedFunctions: [(declaration: FunctionDeclaration?, body: CheckedBody?)] {
        functions.indices.map { index in
            // Find the function's declaration, nil where it failed.
            let id = id(at: index)
            let declaration = declaration(of: id)

            // A function whose declaration failed has no body a later stage could use, and nor has a tainted one.
            let isUsable = declaration != nil && !errors.bodies.isTainted(id)
            return (declaration, isUsable ? body(of: id).body : nil)
        }
    }

    /// The ID of the function at `index` of the module's own.
    private func id(at index: borrowing Int) -> FunctionID {
        FunctionID(index: firstFunction + index)
    }

    /// The function `id`, which the module declares.
    private func function(_ id: borrowing FunctionID) -> DeclaredFunction {
        functions[id.index - firstFunction]
    }

    /// The ID the next function the module declares takes.
    private var nextID: FunctionID {
        id(at: functions.count)
    }

    /// The result type of a call to a function, or nil when it isn't known. A result type that depends on itself is
    /// reported at the call.
    func result(
        of signature: borrowing Signature,
        calledAt range: borrowing SourceLocation,
    ) -> RayoType? {
        switch signature.result {
        // A declared result type is the call's.
        case .type(let type):
            return type

        // A written result type that failed, naming no type, one `main` can't return or one too large for the
        // stack, was reported where it is written.
        case .failed, .tooLargeForStack:
            return nil

        // A body being checked can't give its result type to a call inside it, directly or through other calls.
        case .givenByBody(let id) where errors.bodies.isBeingChecked(id):
            errors.report(.resultDependsOnItself(signature: "\(signature)"), at: copy range)
            return nil

        // Any other body that gives the result type is checked for it, if it hasn't been yet. Its code nests in the
        // call's, so the two count toward one limit.
        case .givenByBody(let id):
            guard errors.bodies.fits(id, nesting: levels(ofBody: id)) else {
                let limit = NestingKind.expression.maximumDepth
                errors.report(.resultTooDeep(signature: "\(signature)", limit: limit), at: copy range)
                return nil
            }
            let result = body(of: id).result
            errors.bodies.nest(id)

            // A body that gives none failed the function's declaration, which taints the body that calls it.
            if result == nil {
                errors.bodies.taint()
            }
            return result
        }
    }

    /// Declares the primary initializer of each struct among `ids` that can be laid out, whose fields `types` gives.
    /// A struct that can't be laid out has none, since no call reaches it.
    private func declarePrimaryInitializers(
        of ids: borrowing [TypeID?],
        in types: borrowing TypeTable,
    ) {
        for case .structure(let id)? in copy ids where !declarations.types.hasFailed(named: id.name) {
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
                    FunctionParameter(label: field.name, convention: .owned, type: field.type),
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
            )
            functions.append(DeclaredFunction(signature: signature, kind: .primaryInitializer(id)))
            declarations.declarePrimaryInitializer(signature, of: id)
        }
    }

    /// Declares each of `cases` as a static function of the enum `owner`.
    private func declareCases(_ cases: borrowing [EnumCase], of owner: borrowing StructID) {
        // Each case is a static member of its enum.
        let id = copy owner
        let namespace = FunctionNamespace.staticMembers(of: id)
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
    /// that has an ID in `typeIDs`, which follows `topLevel.kept`. Returns the first `main` declared, which is where
    /// the program starts.
    private func declareFunctions(withTypeIDs typeIDs: borrowing [TypeID?]) -> FunctionID? {
        var main: FunctionID?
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
                // A type that can't be laid out has no value to call a method on.
                guard case .structure(let id)? = typeID, !declarations.types.hasFailed(named: id.name) else {
                    continue
                }
                declareMembers(of: declaration, in: id)
            case .failed:
                continue
            }
        }
        return main
    }

    /// Declares the static functions and methods in the body of `declaration`, which declares the struct `id`, and the
    /// names of the functions and cases that failed to parse there.
    private func declareMembers(of declaration: borrowing Declaration, in id: borrowing StructID) {
        // Declare each function with a Rayo body.
        let members = declaration.members.lazy.map(\.kind)
        for case .function(let member) in members {
            guard case .body = member.implementation else {
                continue
            }
            _ = declareWritten(member, in: namespace(of: member, in: copy id))
        }

        // A function of the body that failed to parse might have been the one a call means.
        for case .failed(let member) in members {
            guard member.kind == .function, let identifier = member.identifier else {
                continue
            }
            declareFailedMember(identifier, of: id)
        }

        // So might a case.
        guard case .enumeration(let type) = declaration.kind else {
            return
        }
        for identifier in type.failedCases.compactMap(\.self) {
            declareFailedMember(identifier, of: id)
        }
    }

    /// Declares `identifier` as the name of a function or a case that failed to parse in the body of the type `id`,
    /// so its uses report nothing more. Reports the name `_`, which declares nothing.
    private func declareFailedMember(_ identifier: borrowing Identifier, of id: borrowing StructID) {
        guard errors.isNaming(identifier.text, at: identifier.location) else {
            return
        }
        declarations.declareFailedMember(named: identifier.text, of: copy id)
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

    /// The namespace of `member`, a function in the body of the struct `id`: its static functions for a `static func`,
    /// and otherwise its methods, taking `self` as `mutating` or `consuming` says, and borrowed where neither is
    /// written. Reports a modifier that can't join one before it, which is left out.
    private func namespace(of member: borrowing FuncDecl, in id: borrowing StructID) -> FunctionNamespace {
        // Each namespace keeps the ID, so take a copy of the borrowed one.
        let id = copy id

        // A function without a modifier is a method that borrows `self`.
        var namespace = FunctionNamespace.methods(of: id, receiver: .borrowed)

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
                .staticMembers(of: id)
            case .mutating:
                .methods(of: id, receiver: .mutable)
            case .consuming:
                .methods(of: id, receiver: .owned)
            case .extern:
                preconditionFailure("External functions are excluded before declaring members")
            }
        }
        return namespace
    }

    /// Declares `function` in `namespace`, and returns its ID where calls can reach it by its name.
    private func declareWritten(
        _ function: consuming FuncDecl,
        in namespace: consuming FunctionNamespace,
    ) -> FunctionID? {
        // Give the function its ID and its signature, and add it to the checker's functions.
        let id = nextID
        let owner = namespace.owningStruct
        let parameters = function.parameters.map { parameter(from: $0, insideBodyOf: owner) }
        let signature = Signature(
            ownName: function.name,
            target: .callee(.function(id)),
            parameters: parameters,
            result: declaredResult(of: function, id, insideBodyOf: owner),
            namespace: copy namespace,
        )
        functions.append(DeclaredFunction(signature: signature, kind: .function(function)))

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
        }
    }

    /// Declares the method `signature` describes as `name` among the struct `owner`'s, and returns whether calls can
    /// reach it. One that takes the same arguments as an earlier one is reported at `nameRange`, and so is one whose
    /// name a field of the struct has.
    private func declareMethod(
        _ signature: borrowing Signature,
        named name: borrowing String,
        of owner: borrowing StructID,
        at nameRange: borrowing SourceLocation,
    ) -> Bool {
        // Report a name that a field has, which a use couldn't tell from the method's.
        let type = RayoType.named(.structure(copy owner))
        if case .field? = declarations.instanceMember(named: name, of: type, for: .ordinary) {
            let typeName = declarations.typeName(of: type)
            errors.report(.fieldAndMethodShareName(name: copy name, type: typeName), at: copy nameRange)
        }

        // Two methods that differ only in how they take `self` are reported naming both, as each declares it.
        guard let clash = declarations.declareMethod(copy signature, named: name, of: copy owner) else {
            return true
        }
        let code: ErrorCode = if clash.namespace == signature.namespace {
            .functionDeclaredTwice(signature: "\(signature)")
        } else {
            .methodsDifferOnlyInSelf(first: Self.spelling(ofMethod: clash), second: Self.spelling(ofMethod: signature))
        }
        errors.report(code, at: copy nameRange)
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

    /// Declares the static function `signature` describes as `name` among the struct `owner`'s, and returns whether
    /// calls can reach it. One that takes the same arguments as an earlier one is reported at `nameRange`, since no
    /// call could tell the two apart.
    private func declareStatic(
        _ signature: borrowing Signature,
        named name: borrowing String,
        of owner: borrowing StructID,
        at nameRange: borrowing SourceLocation,
    ) -> Bool {
        // Add it to the struct's static functions, unless one there takes the same arguments.
        let isDeclared = declarations.declareStatic(copy signature, named: name, of: copy owner)

        // Report one that isn't added.
        if !isDeclared {
            errors.report(.functionDeclaredTwice(signature: "\(signature)"), at: copy nameRange)
        }
        return isDeclared
    }

    /// Declares `function`, a C function that only `unsafe` code calls. Reports the name `_`, a language other than C,
    /// a parameter or a result that C can't pass, and a C function whose name another has, since both would be one C
    /// symbol.
    private func declareExternal(_ function: borrowing FuncDecl, language: borrowing Identifier) {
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
        let parameters = function.parameters.map(cParameter(from:))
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
            rejectedCFunctions.insert(id)
            return
        }

        // A C function whose name another has already is reported, and fails, so no call reaches it.
        guard cFunctions[function.name] == nil else {
            errors.report(.cSymbolDeclaredTwice(name: function.name), at: function.identifier.location)
            rejectedCFunctions.insert(id)
            return
        }

        // Record it by its C symbol, and declare its name for calls.
        cFunctions[function.name] = CFunction(id: id, signature: signature, declaration: copy function)
        _ = declare(signature, at: function.identifier.location)
    }

    /// Declares the function `signature` describes, whose name the source writes at `nameRange`, and returns whether
    /// calls can reach it by its name. Reports a function whose name belongs to a type, which calls still reach, and
    /// one that takes arguments as a function before it does, which they don't.
    private func declare(_ signature: borrowing Signature, at nameRange: borrowing SourceLocation) -> Bool {
        // Declare the function, and report a name or a signature that is taken.
        let isDeclared = declarations.declare(signature)
        if declarations.kind(of: signature.name) == .type {
            // A function whose name belongs to a type is reported, and still declared: a call looks up functions
            // alone, so it still finds the function, and raises no error of its own.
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
    private func parameter(from parameter: borrowing Param, insideBodyOf owner: borrowing StructID?) -> Parameter {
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
        insideBodyOf owner: borrowing StructID?,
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

    /// Formats the selected code for inclusion in a diagnostic message.
    func diagnosticText(at location: borrowing SourceLocation) -> String {
        let file = module.tokenizedFile(withID: location.file)
        return DiagnosticSourceFormatter(file: file).format(location)
    }

    /// Report a missing entry point unless an earlier error could have hidden its declaration.
    func requireMain() {
        guard main == nil, !mainMayHaveFailed else {
            return
        }
        let start = SourceCoordinate(line: 1, column: 1, offset: 0)
        errors.report(.noMain, at: SourceLocation(start, start))
    }

    /// A malformed function or an unresolved `static if` can hide the program's entry point.
    private var mainMayHaveFailed: Bool {
        // A `main` that the parser skipped, as it skips one after a missing `{`, can't be found.
        if topLevel.mayLackDeclarations {
            return true
        }

        // Otherwise, look for a `main` among the declarations that failed, or whose `static if` did.
        let failedToParse = topLevel.kept.contains { declaration in
            guard case .failed = declaration.kind else {
                return false
            }
            return Self.mayDeclareMain(declaration)
        }
        return failedToParse || topLevel.unresolved.contains(where: Self.mayDeclareMain)
    }

    /// Only a Rayo function can provide the executable's entry point.
    private static func mayDeclareMain(_ declaration: borrowing Declaration) -> Bool {
        switch declaration.kind {
        case .function(let function):
            guard case .body = function.implementation else {
                return false
            }
            return function.name == "main"
        case .failed(let failed):
            return failed.kind == .function && (failed.name == nil || failed.name == "main")
        case .structure,
            .enumeration:
            return false
        }
    }

    /// The declaration of the function `id`, whose body is checked already; nil when its signature failed, its body
    /// gives no result type, which fails it, or it is a C function named `_` or of a symbol another declares.
    private func declaration(of id: borrowing FunctionID) -> FunctionDeclaration? {
        // A function that failed has no declaration.
        let function = function(id)
        guard !function.signature.hasFailed, !rejectedCFunctions.contains(id) else {
            return nil
        }
        guard let result = body(of: id).result else {
            return nil
        }

        // Give each parameter the type it resolves to, so a C alias written there becomes the type it stands for.
        let signature = function.signature
        let parameters = signature.namespace.receiverParameter + signature.parameters.compactMap(\.declared)

        // Declare it by its own name, its owner and its parameters, which give its shown name.
        return FunctionDeclaration(
            ownName: signature.ownName,
            module: module.name,
            parameters: parameters,
            result: result,
            kind: function.kind.functionKind,
            owner: signature.namespace.declaredOwner,
        )
    }

    /// The body of the function `id`, checked when this first asks for it.
    private func body(of id: borrowing FunctionID) -> BodyCheck {
        // The record marks it as being checked while it is, so a call back into it finds the cycle.
        let id = copy id
        return errors.bodies.check(of: id, nesting: levels(ofBody: id)) { checkBody(of: id) }
    }

    /// How many levels deep the code of the function `id`'s body nests, the body itself included, or none where it
    /// writes no body.
    private func levels(ofBody id: borrowing FunctionID) -> Int {
        guard case .function(let declaration) = function(copy id).kind,
              case .body(let block) = declaration.implementation else {
            return 0
        }
        return block.levels + 1
    }

    /// Checks the body of the function `id`.
    private func checkBody(of id: borrowing FunctionID) -> BodyCheck {
        let function = function(id)
        return switch function.kind {
        case .function(let declaration):
            switch declaration.implementation {
            case .body(let block):
                checkBody(block, of: declaration, as: function.signature)
            case .external:
                BodyCheck(result: function.signature.result.type, body: nil)
            }
        case .primaryInitializer(let id),
            .enumCase(let id, _):
            BodyCheck(result: .named(.structure(id)), body: nil)
        }
    }

    /// Checks the body that `function` writes, with its parameters as its first locals, as the body of the function
    /// that `signature` declares.
    private func checkBody(
        _ block: borrowing Block,
        of function: borrowing FuncDecl,
        as signature: borrowing Signature,
    ) -> BodyCheck {
        // Give the body a checker of its own.
        let body = BodyChecker(module: self, function: copy function, declaredAs: copy signature)

        // Check an implicit return against the function's result type.
        if signature.result.type != .void, let value = block.implicitReturn(following: body.reachability) {
            let returned = body.returned(value).flatMap { fittingWhereGivenByBody($0, of: signature) }
            let statements = body.receiverUse + body.statements(returning: returned)
            return BodyCheck(
                result: bodyResult(of: signature, returning: returned),
                body: finished(body, of: statements)
            )
        }

        // Any other body is checked statement by statement, and a missing `return` on a path to its end is reported.
        let statements = body.receiverUse + body.check(block)
        reportMissingReturn(from: block, as: signature, following: body.reachability)
        return BodyCheck(
            result: signature.result.type,
            body: finished(body, of: statements)
        )
    }

    /// The body of `statements`, which `checker` checked. Reports the places that its blocks lend past their ends.
    private func finished(_ checker: borrowing BodyChecker, of statements: consuming [CheckedStmt]) -> CheckedBody {
        // A body with an error may lack the statement that a place's block or its use would come from.
        let body = CheckedBody(locals: checker.locals, statements: statements)
        if !errors.bodies.isCheckingTaintedBody {
            EndedPlaceChecker.check(body, in: self)
        }
        return body
    }

    /// `returned`, the single expression the body of the function that `signature` declares returns, or nil where
    /// it gives the function's result type and is too large for the stack, which is reported.
    private func fittingWhereGivenByBody(
        _ returned: consuming CheckedExpr,
        of signature: borrowing Signature,
    ) -> CheckedExpr? {
        // A written result type was checked where it is written.
        guard case .givenByBody = signature.result else {
            return returned
        }
        return declarations.fittingOnStack(returned, reporting: errors)
    }

    /// The result type of the function that `signature` declares, whose body is a single expression that checks to
    /// `returned`: the declared type, or the expression's when no type is written.
    private func bodyResult(
        of signature: borrowing Signature,
        returning returned: borrowing CheckedExpr?,
    ) -> RayoType? {
        // A declared result type is the function's, whatever the expression's type.
        guard case .givenByBody = signature.result else {
            return signature.result.type
        }
        return (copy returned)?.type
    }

    /// Reports a missing return when a function that promises a value can reach its closing brace.
    private func reportMissingReturn(
        from block: borrowing Block,
        as signature: borrowing Signature,
        following reachability: borrowing Reachability,
    ) {
        // A function that returns Void, or whose result type failed and was reported, needs no `return`; nor does a
        // body that can't run to its end.
        guard let result = signature.result.type, result != .void,
              reachability.canComplete(block) else {
            return
        }
        errors.report(.missingReturn(signature: "\(signature)"), at: block.closingBrace)
    }
}

/// The signature used to check calls and the information needed to check the function itself.
private struct DeclaredFunction {
    /// How the checker finds the function body or determines that it needs none.
    enum Kind {
        /// A function declared in the source file.
        case function(FuncDecl)
        /// The struct's fields supply the initializer's parameters.
        case primaryInitializer(StructID)
        /// The case's payload supplies the parameters. Its position in the enum gives it a zero-based tag.
        case enumCase(StructID, tag: Int)

        /// Keeps the details needed to compile calls after type checking.
        var functionKind: FunctionKind {
            switch self {
            case .function(let declaration):
                switch declaration.implementation {
                case .body:
                    .written
                case .external:
                    .external(symbol: declaration.name)
                }
            case .primaryInitializer(let id):
                .primaryInitializer(id)
            case .enumCase(let id, let tag):
                .enumCase(id, tag: tag)
            }
        }
    }

    var signature: Signature
    var kind: Kind
}
