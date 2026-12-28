import LLVM
import RayoCheckedModule
import RayoIR
import RayoOwnership
import RayoSource

/// Emits a program into an LLVM module of its own, which it owns with the context the module is made in, the builder
/// that adds to it, and the runtime its code calls.
struct ModuleEmitter: ~Copyable {
    let context = Context()
    let module: Module
    let builder: Builder
    /// The path of each source file the program is compiled from, which a panic names the file it happens in by.
    let sourcePaths: SourcePaths
    /// The build the program's code is emitted for.
    let build: Build
    /// The most bytes of stack slots one function's fixed frame may hold on the target, or nil where it may hold any
    /// number. A slot past them is allocated as the function runs.
    let fixedFrameRoom: Int?
    /// The attributes every function the module defines carries, which the target needs of each.
    private let functionAttributes: [FunctionAttribute]
    /// Which arguments of a C function the target's C calling convention has the caller extend.
    private let cArgumentExtension: CArgumentExtension
    private let runtime: Runtime

    /// Makes an empty module named after the compiled file of `sourcePaths`, configured to compile as `target` does,
    /// with the runtime parsed beside it. Throws where `target`'s pointers aren't the size that every pointer's layout
    /// takes.
    init(
        sourcePaths: consuming SourcePaths,
        for target: borrowing TargetMachine,
        build: consuming Build,
        includeEntryPoint: consuming Bool = true,
    ) throws(LLVMError) {
        module = context.makeModule(named: sourcePaths[.compiled])
        builder = context.makeBuilder()
        target.configure(module)

        // Every type is laid out with pointers of one size, which the target's must be.
        let pointerSize = TypeTable.pointerLayout.size
        guard target.pointerSize == pointerSize else {
            throw LLVMError(message: "rayoc lays out a pointer in \(pointerSize) bytes, but '\(target.triple)' has "
                + "\(target.pointerSize)-byte ones")
        }

        let functionAttributes = Self.functionAttributes(for: target)
        runtime = try Runtime(
            in: context,
            for: module,
            functionAttributes: functionAttributes,
            includeEntryPoint: includeEntryPoint
        )
        self.functionAttributes = functionAttributes
        cArgumentExtension = CArgumentExtension(targetName: target.targetName)
        // Beside its slots, a fixed frame holds the registers a function saves and the values it spills, which take
        // far less than the mebibyte left for them here.
        fixedFrameRoom = target.largestFrame.map { $0 - (1 << 20) }
        self.sourcePaths = sourcePaths
        self.build = build
    }

    /// Ends the emitter, handing on the module it emitted into, with the runtime left out.
    consuming func takeModule() -> Module {
        module
    }

    /// Ends the emitter, handing on the module it emitted into, with the runtime linked in.
    consuming func linkedModule() throws(LLVMError) -> Module {
        try runtime.link(into: module)
        return module
    }

    /// Defines the program's functions in the module, and its structs as named LLVM types.
    func emit(_ checked: borrowing OwnershipCheckedModule) {
        // Declare every function the program keeps.
        let program = checked.ir
        let lowering = SignatureLowering(types: LLVMTypes(program.types, in: context))
        let runtimeDeclarations = RuntimeDeclarations(lowering: lowering, in: context)
        let callTargets = Dictionary(uniqueKeysWithValues: program.functions.ids.map {
            ($0, target(of: $0, in: program, using: lowering, runtimeDeclarations: runtimeDeclarations))
        })
        let destroyFunctions = DestroyFunctions(for: program)
        let destroyTargets = Dictionary(uniqueKeysWithValues: destroyFunctions.bodies.map { type, _ in
            (type, declareDestroyFunction(for: type, in: program, using: lowering))
        })

        // Emit the bodies once every function is declared, so a body can call a function that comes after it.
        for (id, body) in program.definedFunctions {
            guard let target = callTargets[id] else {
                preconditionFailure("a function with a body is one the program keeps")
            }

            // Only a function the source writes has a body, and the module declares each such function.
            guard case .function(let declared) = target else {
                preconditionFailure("a primary initializer has no body")
            }

            // Emit the body into the function the module declares for it.
            var emitter = FunctionEmitter(
                body: body,
                of: program.functions[id],
                into: declared,
                callTargets: callTargets,
                destroyFunctions: destroyTargets,
                types: lowering.types,
                runtimeDeclarations: runtimeDeclarations,
                in: self
            )
            emitter.emit(in: self)
        }

        // The functions that destroy values call each other, and the program's `deinit`s.
        emit(
            destroyFunctions,
            into: destroyTargets,
            callTargets: callTargets,
            types: lowering.types,
            runtimeDeclarations: runtimeDeclarations,
        )
    }

    /// Emits the body of each of `functions` into the function that the module declares for its type, one of `targets`,
    /// as `emit(_:)` does the bodies of the program.
    private func emit(
        _ functions: borrowing DestroyFunctions,
        into targets: borrowing [RayoType: DeclaredFunction],
        callTargets: borrowing [FunctionID: CallTarget],
        types: borrowing LLVMTypes,
        runtimeDeclarations: borrowing RuntimeDeclarations,
    ) {
        for (type, body) in functions.bodies {
            guard let declared = targets[type] else {
                preconditionFailure("each function that destroys a value is declared above")
            }
            var emitter = FunctionEmitter(
                body: body,
                of: functions.declaration(destroying: type),
                into: declared,
                callTargets: copy callTargets,
                destroyFunctions: copy targets,
                types: copy types,
                runtimeDeclarations: copy runtimeDeclarations,
                in: self
            )
            emitter.emit(in: self)
        }
    }

    /// Declares the function that destroys a value of `type`, one of the types of `program`, where it lies, by a symbol
    /// that is the type's own.
    private func declareDestroyFunction(
        for type: borrowing RayoType,
        in program: borrowing IRModule,
        using lowering: borrowing SignatureLowering,
    ) -> DeclaredFunction {
        let signature = destructionSignature(for: type, in: program, using: lowering)
        let function = module.addFunction(
            named: Mangler.symbol(destroying: type),
            type: signature.type,
            attributes: functionAttributes,
            parameterAttributes: signature.parameterAttributes,
        )
        return DeclaredFunction(function: function, signature: signature)
    }

    /// The signature of the functions that destroy a value of `type`, one of the types of `program`, where it lies: the
    /// one that every destruction calls, and the type's own `deinit`.
    private func destructionSignature(
        for type: borrowing RayoType,
        in program: borrowing IRModule,
        using lowering: borrowing SignatureLowering,
    ) -> LoweredSignature {
        lowering.lowerDestruction(
            of: copy type,
            keepingAddress: program.pointers.destroying(type, among: program.types).mayKeepLentAddresses,
            in: context,
        )
    }

    /// What a call of the function `id` reaches: a function the module declares for it, or, for a primary
    /// initializer, the struct its calls build in place.
    private func target(
        of id: consuming FunctionID,
        in program: borrowing IRModule,
        using lowering: borrowing SignatureLowering,
        runtimeDeclarations: borrowing RuntimeDeclarations,
    ) -> CallTarget {
        switch program.functions[id].kind {
        case .written:
            .function(declare(id, of: program, using: lowering, runtimeDeclarations: runtimeDeclarations))
        case .primaryInitializer(let structID):
            .primaryInitializer(structID)
        case .enumCase(let id, let tag):
            .enumCase(id, tag: tag)
        case .external(let symbol):
            .function(declareC(program.functions[id], as: symbol, using: lowering))
        }
    }

    /// Declares `function`, a C function that a library the program links defines, by its C name, `symbol`, with the
    /// signature that the target's C calling convention gives it. Where another module declared a C function of that
    /// symbol already, with the same types, as checking makes it, the two are one LLVM function.
    private func declareC(
        _ function: borrowing FunctionDeclaration,
        as symbol: borrowing String,
        using lowering: borrowing SignatureLowering,
    ) -> DeclaredFunction {
        let signature = lowering.lowerC(
            function.parameters,
            returning: function.result,
            on: cArgumentExtension,
            in: context
        )
        let llvmFunction = module.function(named: symbol) ?? module.addFunction(
            named: symbol,
            type: signature.type,
            parameterAttributes: signature.parameterAttributes,
        )
        return DeclaredFunction(function: llvmFunction, signature: signature)
    }

    /// Declares the function `id` by its mangled symbol, such as `.Y4mainF1f0N3std3IntEE`. The program's `main`
    /// takes the signature the runtime's C entry point runs it by, and the runtime's name for it as a second name.
    private func declare(
        _ id: consuming FunctionID,
        of program: borrowing IRModule,
        using lowering: borrowing SignatureLowering,
        runtimeDeclarations: borrowing RuntimeDeclarations,
    ) -> DeclaredFunction {
        // Tell the function that the runtime calls from the others.
        let function = program.functions[id]
        let isMain = id == program.product.main

        // Choose the signature that its callers know it by.
        let signature = if isMain {
            // Checking passes only a `main` that takes nothing and returns nothing, as the runtime calls it.
            runtimeDeclarations.mainSignature
        } else if case .deinitializer(let type) = function.owner {
            // A `deinit` runs on the value where it lies, like the function that destroys the value and calls it.
            destructionSignature(for: .named(.structure(type)), in: program, using: lowering)
        } else {
            lowering.lower(
                function.parameters,
                returning: function.result,
                keepingAddressOf: { [pointers = program.pointers, types = program.types] in
                    pointers.mayKeepAddress(passing: $0, to: .function(id), among: types)
                },
                in: context,
            )
        }
        let llvmFunction = module.addFunction(
            named: Mangler.symbol(of: function),
            type: signature.type,
            attributes: functionAttributes,
            parameterAttributes: signature.parameterAttributes
        )

        // The runtime calls `main` by a name of its own.
        if isMain {
            module.addAlias(named: RuntimeFunction.main.symbol, of: llvmFunction)
        }
        return DeclaredFunction(function: llvmFunction, signature: signature)
    }

    /// The attributes every function needs on `target`, so that a frame of any size is made safely there, and the
    /// system can walk the stack through the function.
    private static func functionAttributes(for target: borrowing TargetMachine) -> [FunctionAttribute] {
        // Windows already probes a frame larger than a page, through `__chkstk`, and its unwinder walks the stack
        // through a function only by the function's unwind table. Elsewhere a large frame is probed only where a
        // function asks for it.
        target.compilesForWindows ? [.unwindTable] : [.inlineStackProbes]
    }
}
