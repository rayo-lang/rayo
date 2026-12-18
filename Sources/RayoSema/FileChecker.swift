import RayoCheckedProgram
import RayoDiagnostics
import RayoSource
import RayoSyntax

/// Checks a file's structs, then its functions, each once. A function whose body gives its result type is checked
/// when a call first needs that type, so a call may come before the function it calls.
final class FileChecker {
    let errors = ErrorList()
    private(set) var declarations: Declarations
    private let file: SourceFile
    /// The module the file's declarations belong to, which qualifies each function's symbol.
    private let module: ModuleName
    /// The machine the file is compiled for, which decides the branch each `static if` takes.
    let target: Target
    /// The file's declarations that the target keeps, and those of each `static if` whose condition failed.
    private let topLevel: TopLevelDeclarations
    /// The ID of the file's first function. The program numbers its modules' functions in one sequence, so a later
    /// module's start after an earlier one's.
    private let firstFunction: Int
    /// The functions the checker declares, in the order of their IDs, from `firstFunction` on.
    private var functions: [DeclaredFunction] = []
    /// The functions a call reaches by their names, in the order the file declares them.
    private var calledByName: [FunctionID] = []
    /// The file's structs, once they are declared.
    private(set) var types = TypeTable.empty
    /// The file's first `main`, once its functions are declared.
    private(set) var main: FunctionID?
    private var bodies: [FunctionID: BodyCheck] = [:]
    /// The functions whose bodies are being checked.
    private var checking: Set<FunctionID> = []
    /// The C functions declared so far, by name, each of which is a C symbol.
    private var cFunctions: [String: CFunction] = [:]
    /// The C functions reported for a C symbol that another C function declares, which fail, so the checked program
    /// declares each symbol once.
    private var rejectedCFunctions: Set<FunctionID> = []

    /// What checking a body gave: the body, nil for a function without one, and its function's result type, which
    /// is nil when it isn't known.
    private struct BodyCheck {
        var result: RayoType?
        var body: CheckedBody?
    }

    /// A C function the file declares: its signature, and its declaration as the source writes it.
    private struct CFunction {
        var id: FunctionID
        var signature: Signature
        var declaration: ExternFuncDecl
    }

    /// The checker of `file`, a program's own module, compiled for `target`, and the checker of `prelude`, std's
    /// prelude, once each has checked every body. The program sees the prelude's declarations where its own leave
    /// them free, and the prelude sees its own alone. The program's functions are numbered first, then the prelude's.
    static func checkedProgram(
        _ file: SourceFile, beside prelude: SourceFile, for target: Target,
    ) -> (program: FileChecker, prelude: FileChecker) {
        let program = FileChecker(file, of: .program, for: target)
        program.declare()
        let std = checkedPrelude(prelude, numberingFunctionsFrom: program.functions.count, for: target)
        program.declarePrelude(std.calledSignatures)
        program.checkCFunctions(beside: std.cFunctions)
        program.checkBodies()
        return (program, std)
    }

    /// The checker of `file`, std's prelude, compiled for `target`, once it has checked every body, numbering its
    /// functions from `firstFunction` on. The prelude sees its own declarations and the built-ins alone.
    private static func checkedPrelude(
        _ file: SourceFile, numberingFunctionsFrom firstFunction: Int, for target: Target,
    ) -> FileChecker {
        let prelude = FileChecker(file, of: .std, numberingFunctionsFrom: firstFunction, for: target)
        prelude.declare()
        prelude.checkBodies()
        return prelude
    }

    /// A checker of `file`, whose declarations belong to `module`, compiled for `target`, which numbers its functions
    /// from `firstFunction` on.
    init(_ file: SourceFile, of module: ModuleName, numberingFunctionsFrom firstFunction: Int = 0, for target: Target) {
        self.file = file
        self.module = module
        self.firstFunction = firstFunction
        self.target = target
        topLevel = TopLevelDeclarations(of: file.items, for: target, reporting: errors)
        // Kept declarations come first, so they give a name its kind before a declaration in a failed `static if` does.
        declarations = Declarations(names: TopLevelNames(of: topLevel.kept + topLevel.unresolved), for: target)

        // A function that failed is declared before any other, so every use of its name finds it: one that failed to
        // parse, and any function of a `static if` whose condition failed. A type that failed is declared with the
        // other types' names.
        for declaration in topLevel.kept {
            guard case .failed(let failed) = declaration, !declaration.declaresType, let name = failed.name else {
                continue
            }
            declarations.declareFailedFunction(named: name)
        }
        for declaration in topLevel.unresolved where !declaration.declaresType {
            if let name = declaration.name { declarations.declareFailedFunction(named: name) }
        }
    }

    /// Declares every struct and function of the file. Every type's name is declared before any struct's fields are
    /// checked, since a field's type may name a struct declared further down the file.
    private func declare() {
        let typeIDs = TypeNameChecker(errors: errors).declare(topLevel.kept, in: &declarations)
        declareUnresolvedTypes()
        types = StructChecker(errors: errors).declare(topLevel.kept, withIDs: typeIDs, in: &declarations)
        declarePrimaryInitializers(of: typeIDs, in: types)
        main = declareFunctions(withTypeIDs: typeIDs)
    }

    /// Declares the prelude's functions, which `signatures` gives, where the file's own types and functions leave
    /// them free.
    private func declarePrelude(_ signatures: [Signature]) {
        declarations.declarePrelude(signatures)
    }

    /// Reports each C function of the file whose name the prelude declares, among `preludeCFunctions`, as a C function
    /// with other types. Both are one C symbol, which takes one set of types, so the file's fails, and the calls of
    /// its name report nothing more.
    private func checkCFunctions(beside preludeCFunctions: [String: CFunction]) {
        for (name, own) in cFunctions {
            guard let prelude = preludeCFunctions[name] else { continue }
            if own.signature.agreesOnCTypes(with: prelude.signature) { continue }
            let code = ErrorCode.cSymbolDeclaredByPrelude(name: name, declaration: spelling(of: prelude.declaration))
            errors.report(code, at: own.declaration.nameRange)
            rejectedCFunctions.insert(own.id)
            declarations.declareFailedFunction(named: name)
        }
    }

    /// A C function's declaration as the source writes it, without its parameters' names, such as
    /// `abs(_: CInt) -> CInt`.
    private func spelling(of function: ExternFuncDecl) -> String {
        let parameters = function.parameters.map { (label: $0.label, type: $0.spelledType) }
        let result = function.result.map { " -> \($0.spelling)" } ?? ""
        return FunctionDeclaration.name(function.name, parameters: parameters) + result
    }

    /// Checks the body of each function the file declares; a file without a `main` is a library, checked the same.
    private func checkBodies() {
        for index in functions.indices { _ = body(of: id(at: index)) }
    }

    /// The signature of each function the file declares that a call reaches by its name, with its result type known.
    /// A function whose declaration failed is left out, since no call can use it.
    private var calledSignatures: [Signature] {
        calledByName.compactMap { id in
            var signature = function(id).signature
            guard !signature.hasFailed, let result = body(of: id).result else { return nil }
            signature.result = .type(result)
            return signature
        }
    }

    /// Each function of the file, in the order of its ID: its declaration, nil where it failed, and its body, nil
    /// where it has none or it is tainted. Only once every body is checked is each one's taint known.
    var checkedFunctions: [(declaration: FunctionDeclaration?, body: CheckedBody?)] {
        functions.indices.map { index in
            let id = id(at: index)
            let declaration = declaration(of: id)
            // A function whose declaration failed has no body a later stage could use, and nor has a tainted one.
            let isUsable = declaration != nil && !errors.taints.functions.contains(id)
            return (declaration, isUsable ? body(of: id).body : nil)
        }
    }

    /// The ID of the function at `index` of the file's own.
    private func id(at index: Int) -> FunctionID {
        FunctionID(index: firstFunction + index)
    }

    /// The function `id`, which the file declares.
    private func function(_ id: FunctionID) -> DeclaredFunction {
        functions[id.index - firstFunction]
    }

    /// The ID the next function the file declares takes.
    private var nextID: FunctionID {
        id(at: functions.count)
    }

    /// The result type of a call to a function, or nil when it isn't known. A result type that depends on itself is
    /// reported at the call.
    func result(of signature: Signature, calledAt range: SourceRange) -> RayoType? {
        switch signature.result {
        // A declared result type is the call's.
        case .type(let type):
            return type

        // A written result type that failed, naming no type, one `main` can't return or one too large for the
        // stack, was reported where it is written.
        case .failed, .tooLargeForStack:
            return nil

        // A body being checked can't give its result type to a call inside it, directly or through other calls.
        case .givenByBody(let id) where checking.contains(id):
            errors.report(.resultDependsOnItself(signature: "\(signature)"), at: range)
            return nil

        // Any other body that gives the result type is checked for it, if it hasn't been yet. A body that gives none
        // failed the function's declaration, which taints the body that calls it.
        case .givenByBody(let id):
            let result = body(of: id).result
            if result == nil { errors.taints.taint() }
            return result
        }
    }

    /// Declares the name of each type of a `static if` whose condition failed as a type that failed, so its uses report
    /// nothing more, unless a type the target keeps has the name already.
    private func declareUnresolvedTypes() {
        for declaration in topLevel.unresolved where declaration.declaresType {
            guard let name = declaration.name, !declarations.types.isDeclared(name) else { continue }
            declarations.types.declareUnparsed(name)
        }
    }

    /// Declares the primary initializer of each struct among `ids` that can be laid out, whose fields `types` gives.
    /// A struct that can't be laid out has none, since no call reaches it.
    private func declarePrimaryInitializers(of ids: [TypeID?], in types: TypeTable) {
        for case .structure(let id)? in ids where !declarations.types.hasFailed(named: id.name) {
            if let cases = types[id].cases {
                declareCases(cases, of: id, in: types)
                continue
            }
            // The initializer takes each field's value, owned and labeled by its name, and makes the struct.
            let initializer = nextID
            let parameters = types[id].fields.map { field in
                Parameter(FunctionParameter(label: field.name, convention: .owned, type: field.type), of: .function,
                          lentTemporary: .unsupported)
            }
            let signature = Signature(name: id.name, target: .callee(.function(initializer)), parameters: parameters,
                                      result: .type(.named(.structure(id))))
            functions.append(DeclaredFunction(signature: signature, kind: .primaryInitializer(id)))
            declarations.declarePrimaryInitializer(signature, of: id)
        }
    }

    private func declareCases(
        _ cases: borrowing [EnumCase], of owner: borrowing StructID, in types: borrowing TypeTable,
    ) {
        let id = copy owner
        let namespace = FunctionNamespace.staticMembers(of: id)
        for (tag, item) in cases.enumerated() {
            let parameters = zip(item.labels, item.fields).map { label, field in
                let part = FunctionParameter(label: label, convention: .owned, type: types[id].fields[field].type)
                return Parameter(part, of: .function, lentTemporary: .unsupported)
            }
            let signature = Signature(
                name: namespace.signatureName(of: item.name), target: .callee(.function(nextID)),
                parameters: parameters, result: .type(.named(.structure(id))), namespace: namespace,
            )
            functions.append(DeclaredFunction(signature: signature, kind: .enumCase(id, tag: tag)))
            _ = declarations.declareStatic(signature, named: item.name, of: id)
        }
    }

    /// Declares the file's functions in source order, and the static functions and methods of each struct among them
    /// that has an ID in `typeIDs`, which follows `topLevel.kept`. Returns the first `main` declared, which is where
    /// the program starts.
    private func declareFunctions(withTypeIDs typeIDs: [TypeID?]) -> FunctionID? {
        var main: FunctionID?
        for (declaration, typeID) in zip(topLevel.kept, typeIDs) {
            switch declaration {
            case .function(let function):
                reportModifiers(of: function)
                guard let id = declareWritten(function, in: .module), function.name == "main" else { continue }
                // A `main` takes no parameters.
                if let first = function.parameters.first { errors.report(.mainTakesParameters, at: first.range) }
                main = main ?? id
            case .externFunction(let function):
                declareExternal(function)
            case .structure, .enumeration:
                let members = declaration.members
                // A type that can't be laid out has no value to call a method on.
                guard case .structure(let id)? = typeID, !declarations.types.hasFailed(named: id.name) else { continue }
                for case .function(let member) in members {
                    _ = declareWritten(member, in: namespace(of: member, in: id))
                }
                // A function of the body that failed to parse might have been the one a call means.
                for case .failed(let member) in members {
                    guard case .function = member.parts, let name = member.name else { continue }
                    declarations.declareFailedMember(named: name, of: id)
                }
            case .failed:
                continue
            }
        }
        return main
    }

    /// Reports each modifier of `function`, which the file declares outside every type's body, where only a member
    /// takes one. The function is still declared, so its calls report nothing more.
    private func reportModifiers(of function: FuncDecl) {
        for modifier in function.modifiers {
            let code: ErrorCode = switch modifier.kind {
            case .static: .staticOutsideType
            case .mutating, .consuming: .methodModifierOutsideType(modifier: modifier.kind.rawValue)
            }
            errors.report(code, at: modifier.range)
        }
    }

    /// The namespace of `member`, a function in the body of the struct `id`: its static functions for a `static func`,
    /// and otherwise its methods, taking `self` as `mutating` or `consuming` says, and borrowed where neither is
    /// written. Reports a modifier that can't join one before it, which is left out.
    private func namespace(of member: FuncDecl, in id: StructID) -> FunctionNamespace {
        var namespace = FunctionNamespace.methods(of: id, receiver: .borrowed)
        var first: FuncModifier?
        for modifier in member.modifiers {
            if let first {
                errors.report(.conflictingModifiers(first: first.kind.rawValue, second: modifier.kind.rawValue),
                              at: modifier.range)
                continue
            }
            first = modifier
            namespace = switch modifier.kind {
            case .static: .staticMembers(of: id)
            case .mutating: .methods(of: id, receiver: .mutable)
            case .consuming: .methods(of: id, receiver: .owned)
            }
        }
        return namespace
    }

    /// Declares `function` in `namespace`, and returns its ID where calls can reach it by its name.
    private func declareWritten(_ function: FuncDecl, in namespace: FunctionNamespace) -> FunctionID? {
        // Give the function its ID and its signature, and add it to the checker's functions. A static function is
        // named after its struct, as an error and the checked program show it.
        let id = nextID
        let owner = namespace.owningStruct
        let parameters = function.parameters.map { parameter(from: $0, insideBodyOf: owner) }
        let signature = Signature(name: namespace.signatureName(of: function.name), target: .callee(.function(id)),
                                  parameters: parameters, result: declaredResult(of: function, id, insideBodyOf: owner),
                                  namespace: namespace)
        functions.append(DeclaredFunction(signature: signature, kind: .written(function)))

        return switch namespace {
        case .module: declare(signature, at: function.nameRange) ? id : nil
        case .staticMembers(let owner):
            declareStatic(signature, named: function.name, of: owner, at: function.nameRange) ? id : nil
        case .methods(let owner, _):
            declareMethod(signature, named: function.name, of: owner, at: function.nameRange) ? id : nil
        }
    }

    /// Declares the method `signature` describes as `name` among the struct `owner`'s, and returns whether calls can
    /// reach it. One that takes the same arguments as an earlier one is reported at `nameRange`, and so is one whose
    /// name a field of the struct has.
    private func declareMethod(_ signature: Signature, named name: String, of owner: StructID,
                               at nameRange: SourceRange) -> Bool {
        if declarations.hasField(named: name, of: owner) {
            let typeName = declarations.typeName(of: .named(.structure(owner)))
            errors.report(.fieldAndMethodShareName(name: name, type: typeName), at: nameRange)
        }

        // Two methods that differ only in how they take `self` are reported naming both, as each declares it.
        guard let clash = declarations.declareMethod(signature, named: name, of: owner) else { return true }
        let code: ErrorCode = if clash.namespace == signature.namespace {
            .functionDeclaredTwice(signature: "\(signature)")
        } else {
            .methodsDifferOnlyInSelf(first: Self.spelling(ofMethod: clash), second: Self.spelling(ofMethod: signature))
        }
        errors.report(code, at: nameRange)
        return false
    }

    /// The method `signature` declares, as its declaration writes it, such as `mutating takeHit(_: Int)`.
    private static func spelling(ofMethod signature: Signature) -> String {
        let modifier = switch signature.namespace.receiver {
        case .mutable?: "mutating "
        case .owned?: "consuming "
        case .borrowed?, nil: ""
        }
        return modifier + "\(signature)"
    }

    /// Declares the static function `signature` describes as `name` among the struct `owner`'s, and returns whether
    /// calls can reach it. One that takes the same arguments as an earlier one is reported at `nameRange`, since no
    /// call could tell the two apart.
    private func declareStatic(_ signature: Signature, named name: String, of owner: StructID,
                               at nameRange: SourceRange) -> Bool {
        let isDeclared = declarations.declareStatic(signature, named: name, of: owner)
        if !isDeclared { errors.report(.functionDeclaredTwice(signature: "\(signature)"), at: nameRange) }
        return isDeclared
    }

    /// Declares `function`, a C function that only `unsafe` code calls. Reports a language other than C, a parameter
    /// or a result that C can't pass, and a C function whose name another has, since both would be one C symbol.
    private func declareExternal(_ function: ExternFuncDecl) {
        // C is the one language whose functions Rayo calls. A function in another fails, so it takes no C symbol,
        // and its uses report nothing more.
        guard function.language == "c" else {
            errors.report(.unknownExternLanguage(language: function.language), at: function.languageRange)
            declarations.declareFailedFunction(named: function.name)
            return
        }

        // Give the function its ID and its signature, and add it to the checker's functions.
        let id = nextID
        let parameters = function.parameters.map(cParameter(from:))
        let signature = Signature(name: function.name, target: .callee(.function(id)), parameters: parameters,
                                  result: cResult(of: function), isUnsafe: true)
        functions.append(DeclaredFunction(signature: signature, kind: .external(function)))

        // A C function whose name another has already is reported, and fails, so no call reaches it.
        guard cFunctions[function.name] == nil else {
            errors.report(.cSymbolDeclaredTwice(name: function.name), at: function.nameRange)
            rejectedCFunctions.insert(id)
            return
        }
        cFunctions[function.name] = CFunction(id: id, signature: signature, declaration: function)
        _ = declare(signature, at: function.nameRange)
    }

    /// Declares the function `signature` describes, whose name the source writes at `nameRange`, and returns whether
    /// calls can reach it by its name. Reports a function whose name belongs to a type, which calls still reach, and
    /// one that takes arguments as a function before it does, which they don't.
    private func declare(_ signature: Signature, at nameRange: SourceRange) -> Bool {
        let isDeclared = declarations.declare(signature)
        if declarations.kind(of: signature.name) == .type {
            // A function whose name belongs to a type is reported, and still declared: a call looks up functions
            // alone, so it still finds the function, and raises no error of its own.
            errors.report(.alreadyDeclared(name: signature.name), at: nameRange)
        } else if !isDeclared {
            // A function with the name, labels and parameter types of one before it is reported, since no call
            // could reach it.
            errors.report(.functionDeclaredTwice(signature: "\(signature)"), at: nameRange)
        }
        if isDeclared, case .callee(.function(let id)) = signature.target { calledByName.append(id) }
        return isDeclared
    }

    /// Makes the signature's parameter from the one the declaration writes: a `&T` parameter borrows its argument,
    /// a `mutable &T` one borrows it for change, and a `T` one owns it. Reports what rayoc doesn't support in it: a
    /// default value, and the type Void, which leaves the parameter without a type, so that its calls report nothing
    /// more.
    private func parameter(from parameter: Param, insideBodyOf owner: StructID?) -> Parameter {
        // A default value is reported, since every call writes every argument.
        if let defaultValue = parameter.defaultValue { errors.report(.defaultArgument, at: defaultValue.range) }

        // Resolve the type the parameter is written with, and the convention its reference, or the lack of one, says.
        let convention: ParameterConvention = switch parameter.convention {
        case nil: .owned
        case .borrowed: .borrowed
        case .mutable: .mutable
        }
        var type = declarations.resolve(parameter.type, insideBodyOf: owner, reporting: errors)
        // A parameter of type Void is reported and keeps no type, since no local holds a Void value.
        if type == .void {
            let code = ErrorCode.voidParameter(name: parameter.name, type: declarations.typeName(of: .void))
            errors.report(code, at: parameter.type.range)
            type = nil
        }
        // So is one too large for the stack, where the call's argument lies.
        if let resolved = type, !declarations.fitsOnStack(resolved, at: parameter.type.range, reporting: errors) {
            type = nil
        }
        // Only a built-in is lent a temporary.
        return Parameter(label: parameter.label, convention: convention, type: type,
                         spelledType: parameter.spelledType, lentTemporary: .unsupported, kind: .function)
    }

    /// Makes the signature's parameter from one that a C function's declaration writes, as a Rayo function's is made.
    /// A reference, or a type that C can't pass, is reported, and leaves the parameter without a type.
    private func cParameter(from written: Param) -> Parameter {
        var parameter = parameter(from: written, insideBodyOf: nil)
        guard let type = parameter.type else { return parameter }

        // A reference is named as the source writes it, and any other type by its name.
        if parameter.convention != .owned {
            errors.report(.unsupportedCType(type: .named(written.spelledType)), at: written.range)
            parameter.type = nil
        } else if !type.passesToC {
            errors.report(.unsupportedCType(type: declarations.typeName(of: type)), at: written.type.range)
            parameter.type = nil
        }
        return parameter
    }

    /// The result type that the C function `function` declares: Void where none is written. A type that C can't
    /// return is reported, and fails the declaration.
    private func cResult(of function: ExternFuncDecl) -> DeclaredResult {
        guard let written = function.result else { return .type(.void) }
        // A written type that names no type was reported where it is written.
        guard let type = declarations.resolve(written, insideBodyOf: nil, reporting: errors) else { return .failed }
        guard type == .void || type.passesToC else {
            errors.report(.unsupportedCType(type: declarations.typeName(of: type)), at: written.range)
            return .failed
        }
        return .type(type)
    }

    /// The result type that `function`, which is `id`, declares in the body of the struct `owner` where there is one,
    /// or `.givenByBody` where its body gives it.
    private func declaredResult(of function: FuncDecl, _ id: FunctionID, insideBodyOf owner: StructID?)
        -> DeclaredResult {
        let isMain = function.name == "main"
        // Without `->`, a body that is a single expression gives the result type, except `main`'s; any other
        // function returns Void.
        guard let written = function.result else {
            return !isMain && function.body.singleExpression != nil ? .givenByBody(id) : .type(.void)
        }
        // A written type that names no type was reported where it is written.
        guard let type = declarations.resolve(written, insideBodyOf: owner, reporting: errors) else { return .failed }
        // A `main` that returns a value is reported.
        if isMain && type != .void {
            errors.report(.mainReturnsNonVoid(type: declarations.typeName(of: .void)), at: written.range)
            return .failed
        }
        // A result lies on the stack of the function that calls it, so one too large for it is reported.
        guard declarations.fitsOnStack(type, at: written.range, reporting: errors) else {
            return .tooLargeForStack(type)
        }
        return .type(type)
    }

    /// The source text that `range` covers, on one line, for an error to name it by.
    func spelling(of range: SourceRange) -> String {
        file.spelling(of: range)
    }

    /// Report a missing entry point unless an earlier error could have hidden its declaration.
    func requireMain() {
        guard main == nil, !mainMayHaveFailed else { return }
        let start = SourceLocation(line: 1, column: 1, offset: 0)
        errors.report(.noMain, at: SourceRange(start, start))
    }

    /// A malformed function or an unresolved `static if` can hide the program's entry point.
    private var mainMayHaveFailed: Bool {
        let failedToParse = topLevel.kept.contains { declaration in
            guard case .failed = declaration else { return false }
            return Self.mayDeclareMain(declaration)
        }
        return failedToParse || topLevel.unresolved.contains(where: Self.mayDeclareMain)
    }

    /// Whether `declaration` may declare a `main`: a function named `main`, or one that failed to parse before its
    /// name.
    private static func mayDeclareMain(_ declaration: Declaration) -> Bool {
        switch declaration {
        case .function(let function): function.name == "main"
        case .failed(let failed):
            if case .function = failed.parts { failed.name == nil || failed.name == "main" } else { false }
        case .externFunction, .structure, .enumeration: false
        }
    }

    /// The declaration of the function `id`, whose body is checked already; nil when its signature failed, its body
    /// gives no result type, which fails it, or it is a C function of a symbol another declares.
    private func declaration(of id: FunctionID) -> FunctionDeclaration? {
        let function = function(id)
        guard !function.signature.hasFailed, !rejectedCFunctions.contains(id) else { return nil }
        guard let result = body(of: id).result else { return nil }
        // The function is named by the types its parameters resolve to, so a C alias written there names the type it
        // stands for, as every later stage does.
        let namespace = function.signature.namespace
        let parameters = namespace.receiverParameter + function.signature.parameters.compactMap(\.declared)
        let name = FunctionDeclaration.name(function.signature.name, parameters: parameters)
        return FunctionDeclaration(name: name, module: module, parameters: parameters, result: result,
                                   kind: function.kind.functionKind, owner: namespace.declaredOwner)
    }

    /// The body of the function `id`, checked when this first asks for it.
    private func body(of id: FunctionID) -> BodyCheck {
        // A body checked already gives what it gave then.
        if let body = bodies[id] { return body }

        // Check the body, marked as being checked while it is, so a call back into it finds the cycle, and so what it
        // reports taints it.
        checking.insert(id)
        let body = errors.taints.checkingBody(of: id) { checkBody(of: id) }
        checking.remove(id)
        bodies[id] = body
        return body
    }

    /// Checks the body of the function `id`.
    private func checkBody(of id: FunctionID) -> BodyCheck {
        let function = function(id)
        return switch function.kind {
        // A function the source writes has the body its declaration holds.
        case .written(let declaration): checkBody(of: declaration, as: function.signature)
        // A primary initializer has no body, and makes its struct.
        case .primaryInitializer(let id), .enumCase(let id, _): BodyCheck(result: .named(.structure(id)), body: nil)
        // A C function's body is C's, and its declaration gives its result type.
        case .external: BodyCheck(result: function.signature.result.type, body: nil)
        }
    }

    /// Checks the body that `function` writes, with its parameters as its first locals, as the body of the function
    /// that `signature` declares.
    private func checkBody(of function: FuncDecl, as signature: Signature) -> BodyCheck {
        // Give the body a checker of its own.
        let body = BodyChecker(file: self, function: function, declaredAs: signature)

        // A function not declared Void, whose body is a single expression, returns the expression's value.
        if signature.result.type != .void, let value = function.body.singleExpression {
            let returned = body.returned(value).flatMap { fittingWhereGivenByBody($0, of: signature) }
            let statements = body.receiverUse + body.statements(returning: returned)
            return BodyCheck(result: bodyResult(of: signature, returning: returned),
                             body: CheckedBody(locals: body.locals, statements: statements))
        }

        // Any other body is checked statement by statement, and a missing `return` on a path to its end is reported.
        let statements = body.receiverUse + body.check(function.body)
        reportMissingReturn(from: function, as: signature)
        return BodyCheck(result: signature.result.type, body: CheckedBody(locals: body.locals, statements: statements))
    }

    /// `returned`, the single expression the body of the function that `signature` declares returns, or nil where
    /// it gives the function's result type and is too large for the stack, which is reported.
    private func fittingWhereGivenByBody(_ returned: CheckedExpr, of signature: Signature) -> CheckedExpr? {
        // A written result type was checked where it is written.
        guard case .givenByBody = signature.result else { return returned }
        return declarations.fittingOnStack(returned, reporting: errors)
    }

    /// The result type of the function that `signature` declares, whose body is a single expression that checks to
    /// `returned`: the declared type, or the expression's when no type is written.
    private func bodyResult(of signature: Signature, returning returned: CheckedExpr?) -> RayoType? {
        // A declared result type is the function's, whatever the expression's type.
        guard case .givenByBody = signature.result else { return signature.result.type }
        return returned?.type
    }

    /// Reports a missing `return` when a run can reach the end of `function`'s body, though the function returns a
    /// value.
    private func reportMissingReturn(from function: FuncDecl, as signature: Signature) {
        // A function that returns Void, or whose result type failed and was reported, needs no `return`; nor does a
        // body that can't run to its end.
        guard let result = signature.result.type, result != .void,
              Reachability(target: target).canComplete(function.body) else {
            return
        }
        errors.report(.missingReturn(signature: "\(signature)"), at: function.body.closingBrace)
    }
}

/// The signature used to check calls and the information needed to check the function itself.
private struct DeclaredFunction {
    /// How the checker finds the function body or determines that it needs none.
    enum Kind {
        /// The checker reads the body from the Rayo declaration.
        case written(FuncDecl)
        /// The struct's fields supply the initializer's parameters.
        case primaryInitializer(StructID)
        /// The case's payload supplies the parameters. Its position in the enum gives it a zero-based tag.
        case enumCase(StructID, tag: Int)
        /// A linked library supplies the body of the C function.
        case external(ExternFuncDecl)

        /// Keeps the details needed to compile calls after type checking.
        var functionKind: FunctionKind {
            switch self {
            case .written: .written
            case .primaryInitializer(let id): .primaryInitializer(id)
            case .enumCase(let id, let tag): .enumCase(id, tag: tag)
            case .external(let declaration): .external(symbol: declaration.name)
            }
        }
    }

    var signature: Signature
    var kind: Kind
}
