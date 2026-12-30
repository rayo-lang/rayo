/// What a call of each function of a program may do through pointers, worked out from the functions' bodies and those
/// of the functions they call, since no signature says what a body does. Every stage that depends on it asks here.
public struct PointerEffects: Equatable, Sendable {
    /// What a call of each function may do, indexed by `FunctionID`.
    private let functions: [CallPointers]
    /// What the code that destroys a value of each struct and enum may do, indexed by `StructID`.
    private let destroyers: [CallPointers]

    /// Reads every body and every type of `program` once, and follows each effect from the functions whose own code has
    /// it to those that call them. So the work grows with the size of the bodies and the types, however long a chain of
    /// calls is, and however many types the values that a body destroys hold.
    public init(of program: borrowing CheckedModule) {
        let (table, types) = (program.functions, program.types)
        var functions = Array(repeating: CallPointers.none, count: table.nextIndex + types.nextIndex)
        var callers = Callers(functions: table.nextIndex, types: types.nextIndex)
        var lenders = callers

        // The code that destroys a value of each type counts as a function of its own, after those of the program. It
        // calls the type's `deinit`, and the code of each type that the value holds, and lends each the value's place
        // or a part of it.
        for type in 0..<types.nextIndex {
            let held = types.typesDestroyed(withValueOf: type)
            callers.add(callers.destroyer(ofTypeAt: type), destroying: held)
            lenders.add(lenders.destroyer(ofTypeAt: type), destroying: held)
        }

        // Find what each function's own code may do, and which functions call it.
        for id in table.ids {
            let function = table[id]
            if case .deinitializer(let type) = function.owner {
                callers.add(callers.destroyer(ofTypeAt: type.index), calling: [id])
                lenders.add(lenders.destroyer(ofTypeAt: type.index), calling: [id])
            }
            if let body = program.bodies[id] {
                var code = PointerCode(in: body.locals, among: types)
                body.walk(&code)
                functions[id.index] = code.own
                callers.add(id.index, calling: code.called)
                callers.add(id.index, destroying: code.destroyed.takeFound())
                lenders.add(id.index, calling: code.lent)
            } else {
                functions[id.index] = CallPointers(ofBodiless: function, among: types)

                // The expression around the call may destroy the value it makes before a value beside it is used.
                callers.add(id.index, destroying: types.destroyedType(in: function.result).map { [$0] } ?? [])
            }
        }

        // Give each caller what the functions it calls may do. A function keeps only an address it is lent, so its
        // caller keeps one with it only where the caller lends on a place of its own caller's.
        callers.spread(\.mayChangePointees, through: &functions)
        lenders.spread(\.mayKeepLentAddresses, through: &functions)
        self.functions = Array(functions.prefix(table.nextIndex))
        destroyers = Array(functions.dropFirst(table.nextIndex))
    }

    /// What a call of `callee`, a built-in or a function of the program, may do.
    public subscript(callee: Callee) -> CallPointers {
        switch callee {
        case .builtin(let builtin):
            builtin.pointers
        case .function(let id):
            functions[id.index]
        }
    }

    /// What destroying a value of `type`, one of the program's `types`, may do. The code that destroys it is lent the
    /// place where it lies.
    public func destroying(_ type: borrowing RayoType, among types: borrowing TypeTable) -> CallPointers {
        types.destroyedType(in: type).map { destroyers[$0.index] } ?? .none
    }

    /// Whether a call of `callee` may keep the address of the place that passes the argument of `parameter`, one of the
    /// callee's: a place lent to it, or one that holds a value it owns, where a `deinit` that destroys the value may
    /// keep the address. The parameter's type is one of the program's `types`.
    public func mayKeepAddress(
        passing parameter: borrowing FunctionParameter,
        to callee: borrowing Callee,
        among types: borrowing TypeTable,
    ) -> Bool {
        self[callee].mayKeepLentAddresses
            || (parameter.convention == .owned && destroying(parameter.type, among: types).mayKeepLentAddresses)
    }

    /// Whether evaluating `expression` may change a place that code around it reads: it runs statements, lends a place
    /// for change, moves a value out of one, or calls a function that may change one through a pointer. An expression
    /// keeps the answer it first gets, so only the effects of the program that holds it may be asked.
    public func mayChangePlaces(evaluating expression: borrowing CheckedExpr) -> Bool {
        switch expression.placeChanges {
        case .never:
            false
        case .throughCalls(let changes):
            changes.settled {
                expression.kind.mayChangePlaces(
                    whereParts: { mayChangePlaces(evaluating: $0) },
                    orCalls: { self[$0].mayChangePointees },
                )
            }
        case .always:
            true
        }
    }

    /// Whether passing `argument` may change a place: a place lent for change does, and evaluating a value may.
    public func mayChangePlaces(passing argument: borrowing CheckedArgument) -> Bool {
        argument.mayChangePlaces { mayChangePlaces(evaluating: $0) }
    }
}

private extension CallPointers {
    /// What a call of `function`, which the program holds no body for, may do, where its types are among `types`.
    init(ofBodiless function: borrowing FunctionDeclaration, among types: borrowing TypeTable) {
        self = switch function.kind {
        // A body that failed to check, or that another module holds, may do anything.
        case .written:
            .any
        // The compiler builds the value from the arguments, and follows no pointer.
        case .primaryInitializer,
            .enumCase:
            .none
        // C code may change a place through any pointer it kept. An address reaches it, or leaves it, only in a value
        // that holds a pointer.
        case .external:
            CallPointers(
                mayChangePointees: true,
                mayKeepLentAddresses: function.parameters.contains { [types = copy types] in
                    types.holdsPointer($0.type)
                } || types.holdsPointer(function.result),
            )
        }
    }
}

/// What the code of one body may do through pointers itself, and the functions it calls.
private struct PointerCode: BodyVisitor, ~Copyable {
    /// What the body's own code may do, whatever the functions it calls do.
    private(set) var own = CallPointers.none
    /// Each function that the body calls, once for each call.
    private(set) var called: [FunctionID] = []
    /// Those called with a place that may lie in one that the body's own caller lent.
    private(set) var lent: [FunctionID] = []
    /// The types that the body destroys values of.
    var destroyed: DestroyedTypes

    /// The locals of the body.
    private let locals: [CheckedLocal]

    /// The code of a body with `locals`, whose types are among `types`.
    init(in locals: consuming [CheckedLocal], among types: consuming TypeTable) {
        self.locals = locals
        destroyed = DestroyedTypes(among: types)
        destroyed.add(ownedBy: self.locals)
    }

    mutating func visit(_ statement: borrowing CheckedStmt) {
        // An assignment changes its place. The other statements change one only in the expressions they hold.
        switch copy statement {
        case .assign(let place, _),
            .makeSelf(let place, _),
            .compoundAssign(let place, _, _):
            change(place)
        case .expression,
            .binding,
            .whileStmt,
            .forStmt,
            .scope,
            .breakStmt,
            .continueStmt,
            .returnStmt:
            break
        }
    }

    mutating func visit(_ expression: borrowing CheckedExpr) {
        destroyed.add(madeBy: expression)
        switch expression.kind {
        // A place that is lent for change may be changed from then on, through the reference that is given it.
        case .place(let place, .lendForChange),
            .place(let place, .move),
            .consume(let place):
            change(place)
        case .call(let callee, let arguments):
            call(callee, passing: arguments)
        case .integerLiteral,
            .floatLiteral,
            .boolLiteral,
            .place,
            .copy,
            .arrayCount,
            .discriminant,
            .unary,
            .binary,
            .shortCircuit,
            .if,
            .match,
            .block,
            .arrayLiteral,
            .filledArray:
            break
        }
    }

    /// Notes a call of `callee` that passes `arguments`.
    private mutating func call(_ callee: borrowing Callee, passing arguments: borrowing [CheckedArgument]) {
        // Note each place that the call is lent for change.
        for case .mutable(let place) in copy arguments {
            change(place)
        }

        // What a built-in does counts here, and what a function does is followed from its own body.
        let lendsArgument = arguments.contains { mayLendArgument($0) }
        switch copy callee {
        case .builtin(let builtin):
            own.mayChangePointees = own.mayChangePointees || builtin.pointers.mayChangePointees
            own.mayKeepLentAddresses = own.mayKeepLentAddresses
                || (lendsArgument && builtin.pointers.mayKeepLentAddresses)
        case .function(let id):
            called.append(id)
            if lendsArgument {
                lent.append(id)
            }
        }
    }

    /// Notes a change of `place`, which goes through a pointer where the place may lie at one.
    private mutating func change(_ place: borrowing CheckedPlace) {
        let liesAtPointer = switch place.root {
        case .pointee:
            true
        // A branch may lend the place that a temporary stands for, wherever it lies.
        case .temporary(let value):
            value.lendsPlace
        // A change through a reference was noted where the reference was given its place.
        case .local:
            false
        }
        own.mayChangePointees = own.mayChangePointees || liesAtPointer
    }

    /// Whether `argument` lends a place that may lie in an argument of the body's own function.
    private func mayLendArgument(_ argument: borrowing CheckedArgument) -> Bool {
        switch copy argument {
        case .mutable(let place):
            mayLieInArgument(place)
        case .borrowed(let value):
            if case .place(let place, _) = value.kind {
                mayLieInArgument(place)
            } else {
                value.lendsPlace
            }
        // The callee takes the value itself, wherever it was.
        case .owned:
            false
        }
    }

    /// Whether `place` may lie in an argument of the body's own function: in a parameter, or where a reference or a
    /// branch leads, which may be to one. The address of a pointee is one that some code already took.
    private func mayLieInArgument(_ place: borrowing CheckedPlace) -> Bool {
        switch place.root {
        case .local(let local, _):
            switch locals[local.index].kind {
            case .parameter,
                .deinitSelf,
                .refLet,
                .refVar:
                true
            case .let,
                .var,
                .ownedPart,
                .initSelf:
                false
            }
        case .temporary(let value):
            value.lendsPlace
        case .pointee:
            false
        }
    }
}

/// Which functions call each function of a program, the code that destroys a value of each type included.
private struct Callers {
    /// The callers of each function. A function of the program goes by the index of its `FunctionID`, and the code that
    /// destroys a value of each type comes after them, in the order of the types.
    private var callers: [[Int]]
    private let functionCount: Int

    /// The callers of a program's functions, of which there are `functions`, and of the code that destroys a value of
    /// each of its types, of which there are `types`. None is called yet.
    init(functions: consuming Int, types: borrowing Int) {
        callers = Array(repeating: [], count: functions + types)
        functionCount = functions
    }

    /// The code that destroys a value of the type at `index`.
    func destroyer(ofTypeAt index: borrowing Int) -> Int {
        functionCount + index
    }

    /// Adds `caller`, which calls each of `callees`.
    mutating func add(_ caller: borrowing Int, calling callees: borrowing [FunctionID]) {
        for callee in copy callees {
            callers[callee.index].append(copy caller)
        }
    }

    /// Adds `caller`, which destroys values of each of `types`.
    mutating func add(_ caller: borrowing Int, destroying types: borrowing [StructID]) {
        for type in copy types {
            callers[destroyer(ofTypeAt: type.index)].append(copy caller)
        }
    }

    /// Sets `effect` in each of `functions` that leads through calls to one that has it. Each function is followed to
    /// its callers once, when it first has the effect, so functions that call each other end the walk too.
    func spread(
        _ effect: borrowing WritableKeyPath<CallPointers, Bool>,
        through functions: inout [CallPointers],
    ) {
        // Start from the functions that have the effect.
        let effect = copy effect
        var unfollowed = functions.indices.filter { [functions = copy functions] in
            functions[$0][keyPath: effect]
        }

        // Give it to the callers of each, and follow those that didn't have it.
        while let callee = unfollowed.popLast() {
            for caller in callers[callee] where !functions[caller][keyPath: effect] {
                functions[caller][keyPath: effect] = true
                unfollowed.append(caller)
            }
        }
    }
}
