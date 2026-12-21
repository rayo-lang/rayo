import LLVM
import RayoIR
import RayoSource

/// A backend that generates object bytes for a checked build product.
public protocol ObjectCodeEmitter {
    static func objectCode(
        for product: borrowing BuildProduct,
        sourcePaths: borrowing SourcePaths,
        build: borrowing Build,
    ) throws(LLVMError) -> [UInt8]
}

/// Compiles Rayo IR to object code for the host, through LLVM.
public enum LLVMEmitter: ObjectCodeEmitter {
    /// Emit one host object file with the symbols required by its callers.
    public static func objectCode(
        for product: borrowing BuildProduct,
        sourcePaths: consuming SourcePaths,
        build: consuming Build,
    ) throws(LLVMError) -> [UInt8] {
        // Only an executable needs the runtime's C entry point.
        let target = try TargetMachine(optimizes: build.optimizes)
        let emitter = try ModuleEmitter(
            sourcePaths: sourcePaths,
            for: target,
            build: build,
            includeEntryPoint: product.main != nil
        )
        emitter.emit(product)

        // Keep runtime support and dependency definitions local to the object.
        let module = try emitter.linkedModule()
        try ready(module, for: target, exporting: exports(of: product))
        return try writeObjectCode(of: module, for: target)
    }

    private static func exports(of product: borrowing BuildProduct) -> Set<String> {
        switch product {
        case .executable:
            return [Runtime.entryPoint]
        case .library(let module):
            return Set(module.definedFunctions.compactMap { id, _ in
                let function = module.functions[id]
                return function.module == module.name ? Mangler.symbol(of: function) : nil
            })
        }
    }

    /// Readies `module` to compile as `target`'s build: hides every definition but the functions `exported` names
    /// from code outside the module, checks the module is well formed, and optimises it if `target` optimises.
    /// Throws the errors LLVM has reported in the module's context, if any.
    static func ready(
        _ module: borrowing Module,
        for target: borrowing TargetMachine,
        exporting exported: borrowing Set<String>,
    ) throws(LLVMError) {
        module.hideDefinitions(except: exported)
        try module.verify()
        if target.optimizes {
            try target.optimize(module)
        }
        try module.checkReportedErrors()
    }

    /// Writes the object code of `module`, once it is ready, as `target` compiles it, and returns it.
    static func writeObjectCode(of module: borrowing Module, for target: borrowing TargetMachine) throws(LLVMError)
        -> [UInt8] {
        let objectCode = try target.objectCode(of: module)
        // LLVM can report an error as it writes object code and write it all the same, wrongly.
        try module.checkReportedErrors()
        return objectCode
    }
}
