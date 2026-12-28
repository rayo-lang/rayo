import LLVM
import RayoCheckedModule

/// The type of each runtime function, made once for a program, which the program's module declares the function with:
/// the program's `main` where the module defines it, and the panic the first time the program's code calls it.
struct RuntimeDeclarations {
    /// The signature of the program's `main`, which takes nothing and returns nothing, as the runtime calls it.
    let mainSignature: LoweredSignature
    /// The type of the panic, which takes a pointer to its message's bytes and their count as an Int. The runtime
    /// defines the panic and no Rayo code declares it, so its type is built here and not lowered from a signature.
    private let panicType: FunctionType

    /// Lowers the signature of `main` with `lowering` and builds the panic's type, both in `context`.
    init(lowering: borrowing SignatureLowering, in context: borrowing Context) {
        mainSignature = lowering.lower([], returning: .void, keepingAddressOf: { _ in false }, in: context)
        let length = lowering.types.format(of: .int).type
        panicType = context.functionType(returning: context.voidType, taking: [context.pointerType, length])
    }

    /// The LLVM type the program declares `function` with.
    func type(of function: borrowing RuntimeFunction) -> FunctionType {
        switch function {
        case .main:
            mainSignature.type
        case .panic:
            panicType
        }
    }

    /// The panic, declared in `module`, unless the module declares it already.
    func panic(in module: borrowing Module) -> Function {
        if let declared = module.function(named: RuntimeFunction.panic.symbol) {
            return declared
        }
        return module.addFunction(named: RuntimeFunction.panic.symbol, type: panicType)
    }
}
