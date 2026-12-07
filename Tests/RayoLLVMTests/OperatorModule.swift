import LLVM
@testable import RayoLLVM
import RayoCheckedProgram
import RayoIR
import RayoSource

/// A module for the host, into which a debug or a release build's operators are emitted in functions of their own,
/// each operator at `range`. An expression that `define` takes emits its operators by calling the module.
struct OperatorModule: ~Copyable {
    /// The type of the operands of a function's operators.
    enum Operands: Equatable {
        case ints
        /// UInts, which the function takes as the Ints of their bits.
        case uints
        /// Bools, which the function takes as the Ints 0 and 1.
        case bools
    }

    /// The source range, in main.rayo, of every operator the module emits.
    static let range = SourceRange(
        SourceLocation(line: 3, column: 7, offset: 20), SourceLocation(line: 3, column: 12, offset: 25),
    )

    private let programModule: ProgramModule
    private let types: LLVMTypes
    /// The runtime's functions, which an operator's panic calls.
    private let runtimeDeclarations: RuntimeDeclarations
    /// The operators of the function that `define` is defining. Only `define` hands the module to an expression, once
    /// it has made them.
    private var operators: OperatorEmitter?
    /// The type of the integers the function that `define` is defining computes on.
    private var integerType = ScalarType.int

    init(for build: Build) throws(LLVMError) {
        programModule = try ProgramModule(for: build)
        types = LLVMTypes(TypeTable(structs: []), in: programModule.emitter.context)
        let lowering = SignatureLowering(types: types)
        runtimeDeclarations = RuntimeDeclarations(lowering: lowering, in: programModule.emitter.context)
    }

    /// The LLVM types of an Int, which every function takes and returns, and of a Bool.
    private var int64: AnyIntegerType { types.format(of: .int).type }
    private var bool: AnyIntegerType { types.format(of: .bool).type }

    private var program: ProgramEmitter {
        borrow { programModule.emitter }
    }

    /// Ends the module, handing on the LLVM module it emitted into.
    consuming func takeModule() -> Module {
        programModule.takeModule()
    }

    /// Defines `name(i64, i64) -> i64`, which takes its parameters as the type `operands` names and returns what
    /// `expression` makes of them, a Bool as 0 or 1. Returns the function, and whether it returns a Bool.
    mutating func define(
        _ name: String, on operands: Operands,
        _ expression: (borrowing OperatorModule, AnyValue, AnyValue) -> AnyValue,
    ) -> (function: Function, givesBool: Bool) {
        // Make the function, and its operators.
        let function = beginFunction(name, taking: [int64, int64])
        operators = makeOperators(into: function)
        integerType = operands == .uints ? .uint : .int

        // Emit the operators on the parameters, narrowed to Bools where the operands are. The function takes Ints, so
        // each parameter is one.
        let ints = (0..<2).map { IntValue<I64>(function.parameter(at: $0))! }
        let parameters = ints.map { narrowed($0, to: operands) }
        let value = expression(self, parameters[0], parameters[1])

        // Return the result, widened to an Int where it is a Bool.
        let boolResult = IntValue<I1>(value)
        let result = if let boolResult { widened(boolResult) } else { value }
        program.builder.return(result)
        return (function, boolResult != nil)
    }

    /// Defines `name() -> i64` to return what `function` returns on `left` and `right`.
    func defineCall(_ name: String, of function: Function, _ left: Int64, _ right: Int64) -> Function {
        let caller = beginFunction(name, taking: [])
        // Every operator gives a value, so the call does too.
        let result = program.builder.call(function, [int64.constant(Int128(left)), int64.constant(Int128(right))])!
        program.builder.return(result)
        return caller
    }

    /// Readies the module to run as the compiler readies a program's for the build, exporting the functions
    /// `exported` names where the compiler would export only the program's entry point. The runtime is left out, so
    /// that the stand-in for its panic catches a panic.
    func ready(exporting exported: Set<String>) throws {
        try LLVMEmitter.ready(program.module, for: programModule.target, exporting: exported)
    }

    /// Emits `left op right`, on two integers of the function's integer type or two Bools.
    func callAsFunction(_ op: IRBinaryOperator, _ left: AnyValue, _ right: AnyValue) -> AnyValue {
        operators!.emit(op, left, right, of: type(of: left), at: Self.range, in: program)
    }

    /// Emits `left op right`, where `right` is a constant of the function's integer type, given by its bits.
    func callAsFunction(_ op: IRBinaryOperator, _ left: AnyValue, _ right: Int64) -> AnyValue {
        self(op, left, int64.constant(Int128(right)).anyValue)
    }

    /// Emits `op operand`, on an integer of the function's integer type or a Bool.
    func callAsFunction(_ op: IRUnaryOperator, _ operand: AnyValue) -> AnyValue {
        operators!.emit(op, on: operand, of: type(of: operand), at: Self.range, in: program)
    }

    /// Emits the conversion of `value`, an integer of the function's integer type, to the other integer type.
    func convert(_ value: AnyValue) -> AnyValue {
        let other: ScalarType = integerType == .int ? .uint : .int
        return operators!.emitConversion(of: value, from: integerType, to: other, at: Self.range, in: program)
    }

    /// Defines `name(i64, i64) -> i64`, which converts the low bits of its first parameter, an integer of `source`,
    /// to the integer type `target`, and returns the result widened to 64 bits as `target`'s signedness says.
    mutating func defineConversion(_ name: String, from source: ScalarType, to target: ScalarType) -> Function {
        let function = beginFunction(name, taking: [int64, int64])
        operators = makeOperators(into: function)

        // The parameter's low bits are the value to convert, and the converted value is returned as an Int's bits.
        let value = resized(AnyIntValue(function.parameter(at: 0))!, from: .int, to: source)
        let converted = operators!.emitConversion(of: value.anyValue, from: source, to: target, at: Self.range,
                                                  in: program)
        program.builder.return(resized(AnyIntValue(converted)!, from: target, to: .int))
        return function
    }

    /// `value`, an integer of `source`, cut to the low bits that `target` holds, or widened to `target` as `source`'s
    /// signedness says.
    private func resized(_ value: AnyIntValue, from source: ScalarType, to target: ScalarType) -> AnyIntValue {
        let type = types.format(of: target).type
        return if type.bitWidth < value.bitWidth {
            program.builder.truncate(value, to: type)
        } else if type.bitWidth == value.bitWidth {
            value
        } else if source.isSigned {
            program.builder.signExtend(value, to: type)
        } else {
            program.builder.zeroExtend(value, to: type)
        }
    }

    /// The Rayo type of `value`, an integer of the function's integer type or a Bool.
    private func type(of value: AnyValue) -> RayoType {
        IntValue<I1>(value) == nil ? .scalar(integerType) : .bool
    }

    /// The operators of `function`, whose panics call the runtime's panic as those of the program's own code do.
    private func makeOperators(into function: Function) -> OperatorEmitter {
        let panics = PanicEmitter(
            into: function, declaredIn: .program, runtimeDeclarations: runtimeDeclarations, types: types,
        )
        return OperatorEmitter(types: types, panics: panics)
    }

    /// Adds `name`, returning an Int, and positions the builder at the end of its entry block.
    private func beginFunction(_ name: String, taking parameters: [any TypeHandle]) -> Function {
        let type = program.context.functionType(returning: int64, taking: parameters)
        let function = program.module.addFunction(named: name, type: type)
        program.builder.position(atEndOf: program.context.appendBlock(named: "entry", to: function))
        return function
    }

    /// `parameter`, an Int, as the type `operands` names.
    private func narrowed(_ parameter: IntValue<I64>, to operands: Operands) -> AnyValue {
        // A Bool is the Int's low bit.
        guard operands == .bools else { return parameter.anyValue }
        return program.builder.truncate(parameter, to: bool).anyValue
    }

    /// `value`, a Bool, as the Int 0 or 1.
    private func widened(_ value: IntValue<I1>) -> AnyValue {
        program.builder.zeroExtend(value, to: int64).anyValue
    }
}
