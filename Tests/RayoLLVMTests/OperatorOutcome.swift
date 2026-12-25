@testable import RayoLLVM
import RayoCheckedModule
import RayoIR
import Testing

/// What an operator came to when its emitted code ran: the value it gave, or the message of the panic it reported.
enum OperatorOutcome: Equatable {
    case int(Int64)
    case uint(UInt64)
    case bool(Bool)
    /// A float, by its bits, so that a zero's sign counts.
    case float(bits: UInt64)
    case panic(String)

    /// The panic that the operator of an operator function, which starts at line 2, column 5, of main.rayo, reports
    /// for `reason`.
    static func panics(_ reason: String) -> OperatorOutcome {
        .panic("main.rayo:2:5: panic: \(reason)\n")
    }

    /// The float `value`, as one of `type`.
    static func float(_ value: Double, of type: ScalarType) -> OperatorOutcome {
        .float(bits: UInt64(bitPattern: floatBits(of: value, as: type)))
    }

    /// What a function that returned `bits`, a value of `type`, gave. A Bool, or an integer narrower than 64 bits,
    /// comes back in the low bits of the register, whose others the function may leave as they were.
    init(returned bits: Int64, as type: ScalarType) {
        // Shifting the type's bits to the top and back drops the others, and extends the value as its type says.
        let unused = Int64(64 - type.bitWidth)
        self = if type.isFloatingPoint {
            .float(bits: (UInt64(bitPattern: bits) << unused) >> unused)
        } else if !type.isInteger {
            .bool(bits & 1 != 0)
        } else if type.isSigned {
            .int((bits << unused) >> unused)
        } else {
            .uint((UInt64(bitPattern: bits) << unused) >> unused)
        }
    }
}

/// What `left op right` comes to on two Ints, emitted as `build` does, and run in this process.
func outcome(of op: String, _ left: Int64, _ right: Int64, in build: Build) throws -> OperatorOutcome {
    try outcome(of: "a \(op) b", on: [left, right], of: .int, giving: resultType(of: op, on: .int), in: build)
}

/// What `left op right` comes to on two Bools, run in this process.
func outcome(of op: String, _ left: Bool, _ right: Bool) throws -> OperatorOutcome {
    try outcome(of: "a \(op) b", on: [left ? 1 : 0, right ? 1 : 0], of: .bool, giving: .bool, in: .debug)
}

/// What `left op right` comes to on two UInts, emitted as `build` does, and run in this process.
func unsignedOutcome(of op: String, _ left: UInt64, _ right: UInt64, in build: Build) throws -> OperatorOutcome {
    let operands = [Int64(bitPattern: left), Int64(bitPattern: right)]
    return try outcome(of: "a \(op) b", on: operands, of: .uint, giving: resultType(of: op, on: .uint), in: build)
}

/// What `op operand` comes to on an Int, emitted as `build` does, and run in this process.
func outcome(of op: String, _ operand: Int64, in build: Build) throws -> OperatorOutcome {
    try outcome(of: "\(op)a", on: [operand], of: .int, giving: .int, in: build)
}

/// What `op operand` comes to on a Bool, run in this process.
func outcome(of op: String, _ operand: Bool) throws -> OperatorOutcome {
    try outcome(of: "\(op)a", on: [operand ? 1 : 0], of: .bool, giving: .bool, in: .debug)
}

/// What converting the low bits of `value`, an integer of `source`, to the integer type `target` comes to, emitted as
/// `build` does, and run in this process.
func conversionOutcome(
    of value: Int64, from source: ScalarType, to target: ScalarType, in build: Build,
) throws -> OperatorOutcome {
    try outcome(of: "\(target)(a)", on: [value], of: source, giving: target, in: build)
}

/// What `expression`, a Bool written on the Int `a`, comes to in a release build, where overflow isn't checked and
/// the optimiser runs, on `operand` in this process.
func releaseOutcome(of operand: Int64, _ expression: String) throws -> OperatorOutcome {
    try outcome(of: expression, on: [operand], of: .int, giving: .bool, in: .release)
}

/// What `expression`, written on the floats `a` and `b` of `type` that `operands` holds, comes to as a value of
/// `resultType`, emitted as `build` does, and run in this process.
func outcome(
    of expression: String,
    onFloats operands: [Double],
    of type: ScalarType,
    giving resultType: ScalarType,
    in build: Build,
) throws -> OperatorOutcome {
    let bits = operands.map { floatBits(of: $0, as: type) }
    return try outcome(of: expression, on: bits, of: type, giving: resultType, in: build)
}

/// The bits of `value` rounded to `type`, a float type, in the low bits of the result.
private func floatBits(of value: Double, as type: ScalarType) -> Int64 {
    type == .float ? Int64(Float(value).bitPattern) : Int64(bitPattern: value.bitPattern)
}

/// The type of the value that the operator `op` gives on two operands of `type`: a comparison's is a Bool.
private func resultType(of op: String, on type: ScalarType) -> ScalarType {
    ["==", "!=", "<", "<=", ">", ">="].contains(op) ? .bool : type
}

/// Emits the function `f` of an operator program, as `build` does, and runs it on `operands`, the bits of values of
/// `operandType`, in this process.
private func outcome(
    of expression: borrowing String,
    on operands: borrowing [Int64],
    of operandType: borrowing ScalarType,
    giving resultType: borrowing ScalarType,
    in build: borrowing Build,
) throws -> OperatorOutcome {
    // Compile a program that calls `f`, and find the symbol `f` is emitted under.
    let source = operatorProgram(expression, taking: operands.count, of: operandType, giving: resultType)
    let program = try executable(source)
    let passedType = bitsType(of: operandType)
    let name = "main.f(\(Array(repeating: "_: \(passedType)", count: operands.count).joined(separator: ", ")))"
    let symbol = try symbol(of: name, in: program.ir)

    // Run `f` in this process, exported so that the optimiser keeps it, and read what it came to as the type it gave.
    let jit = try jit(program, in: build, exporting: [symbol])
    let call = if operands.count == 1 {
        try jit.call(symbol, operands[0])
    } else {
        try jit.call(symbol, operands[0], operands[1])
    }
    return switch call {
    case .returned(let bits):
        OperatorOutcome(returned: bits, as: copy resultType)
    case .panicked(let message):
        .panic(message)
    }
}

/// The type that a value of `type` crosses the boundary of a function under test as: a float as the unsigned integer of
/// its bits, since this process passes and takes integers, and any other value as itself.
private func bitsType(of type: ScalarType) -> ScalarType {
    switch type {
    case .float:
        .uint32
    case .double:
        .uint64
    default:
        type
    }
}

/// A program whose function `f` takes the bits of `count` operands of `operandType`, `a` and then `b`, and returns
/// those of `expression` of them, a value of `resultType`, which starts at line 2, column 5. `main` calls `f`, so
/// checking keeps it.
private func operatorProgram(
    _ expression: String, taking count: Int, of operandType: ScalarType, giving resultType: ScalarType,
) -> String {
    // Write `f` on the operands themselves where neither they nor the result are floats.
    let names = ["a", "b"].prefix(count)
    let (passedType, returnedType) = (bitsType(of: operandType), bitsType(of: resultType))
    let zeros = Array(repeating: operandType == .bool ? "false" : "0", count: count).joined(separator: ", ")
    let main = "func main() {\n    _ = f(\(zeros))\n}"
    let computes = passedType == operandType && returnedType == resultType
    let parameters = names.map { "_ \($0): \(operandType)" }.joined(separator: ", ")
    let computed = """
        func \(computes ? "f" : "compute")(\(parameters)) -> \(resultType) {
            \(expression)
        }
        \(main)
        """
    if computes {
        return computed
    }

    // Otherwise have `f` read each operand from its bits, and return the bits of the result.
    let reads = names.map { "    let \($0) = unsafe ptr(to: \($0)Bits).cast(to: \(operandType).self).pointee" }
    return """
        \(computed)
        func f(\(names.map { "_ \($0)Bits: \(passedType)" }.joined(separator: ", "))) -> \(returnedType) {
        \(reads.joined(separator: "\n"))
            let result = compute(\(names.joined(separator: ", ")))
            return unsafe ptr(to: result).cast(to: \(returnedType).self).pointee
        }
        """
}
