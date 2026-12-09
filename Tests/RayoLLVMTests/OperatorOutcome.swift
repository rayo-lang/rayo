@testable import RayoLLVM
import RayoCheckedProgram
import RayoIR
import Testing

/// What an operator came to when its emitted code ran: the value it gave, or the message of the panic it reported.
enum OperatorOutcome: Equatable {
    case int(Int64)
    case uint(UInt64)
    case bool(Bool)
    case panic(String)

    /// The panic that the operator of an operator function, which starts at line 2, column 5, of main.rayo, reports
    /// for `reason`.
    static func panics(_ reason: String) -> OperatorOutcome {
        .panic("main.rayo:2:5: panic: \(reason)\n")
    }

    /// What a function that returned `bits`, a value of `type`, gave. A Bool, or an integer narrower than 64 bits,
    /// comes back in the low bits of the register, whose others the function may leave as they were.
    init(returned bits: Int64, as type: ScalarType) {
        // Shifting the type's bits to the top and back drops the others, and extends the value as its type says.
        let unused = Int64(64 - type.bitWidth)
        self = if !type.isInteger {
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

/// What `left op right` comes to on two Ints, where the operator wraps on overflow, emitted as `build` does, and run
/// in this process. No source writes an operator that wraps, so the IR of the checked operator is rewritten to wrap.
func wrappingOutcome(of op: String, _ left: Int64, _ right: Int64, in build: Build) throws -> OperatorOutcome {
    try outcome(of: "a \(op) b", on: [left, right], of: .int, giving: .int, in: build) { value in
        guard case .binary(let checked, let left, let right) = value else { return value }
        return .binary(wrapping(checked), left, right)
    }
}

/// What `op operand` comes to on an Int, where the operator wraps on overflow, emitted as `build` does, and run in
/// this process. No source writes an operator that wraps, so the IR of the checked operator is rewritten to wrap.
func wrappingOutcome(of op: String, _ operand: Int64, in build: Build) throws -> OperatorOutcome {
    try outcome(of: "\(op)a", on: [operand], of: .int, giving: .int, in: build) { value in
        guard case .unary(.negate(.checked), let operand) = value else { return value }
        return .unary(.negate(.wrapping), operand)
    }
}

/// The type of the value that the operator `op` gives on two operands of `type`: a comparison's is a Bool.
private func resultType(of op: String, on type: ScalarType) -> ScalarType {
    ["==", "!=", "<", "<=", ">", ">="].contains(op) ? .bool : type
}

/// `op`, an arithmetic operator that checks for overflow, made to wrap on overflow instead.
private func wrapping(_ op: IRBinaryOperator) -> IRBinaryOperator {
    switch op {
    case .add(.checked): .add(.wrapping)
    case .subtract(.checked): .subtract(.wrapping)
    case .multiply(.checked): .multiply(.wrapping)
    case .divide(.checked): .divide(.wrapping)
    default: op
    }
}

/// Emits the function `f` of an operator program, as `build` does, with `rewrite` applied to each value its statements
/// compute, and runs it on `operands`, the bits of values of `operandType`, in this process.
private func outcome(
    of expression: String, on operands: [Int64], of operandType: ScalarType, giving resultType: ScalarType,
    in build: Build, rewriting rewrite: (Rvalue) -> Rvalue = { $0 },
) throws -> OperatorOutcome {
    // Lower the program, and rewrite what `f` computes.
    let source = operatorProgram(expression, taking: operands.count, of: operandType, giving: resultType)
    var program = try ownedProgram(source)
    let symbol = "main.f(\(Array(repeating: "_: \(operandType)", count: operands.count).joined(separator: ", ")))"
    let f = try functionID(named: symbol, in: program)
    program.bodies[f] = try #require(program.bodies[f]).rewritingComputedValues(rewrite)

    // Run `f` in this process, exported so that the optimiser keeps it, and read what it came to as the type it gave.
    let jit = try jit(executable(program), in: build, exporting: [symbol])
    let call = if operands.count == 1 {
        try jit.call(symbol, operands[0])
    } else {
        try jit.call(symbol, operands[0], operands[1])
    }
    return switch call {
    case .returned(let bits): OperatorOutcome(returned: bits, as: resultType)
    case .panicked(let message): .panic(message)
    }
}

/// A program whose function `f` takes `count` operands of `operandType`, `a` and then `b`, and returns `expression` of
/// them, a value of `resultType`, which starts at line 2, column 5. `main` calls `f`, so checking keeps it.
private func operatorProgram(
    _ expression: String, taking count: Int, of operandType: ScalarType, giving resultType: ScalarType,
) -> String {
    let parameters = ["a", "b"].prefix(count).map { "_ \($0): \(operandType)" }
    let zeros = Array(repeating: operandType == .bool ? "false" : "0", count: count)
    return """
        func f(\(parameters.joined(separator: ", "))) -> \(resultType) {
            \(expression)
        }
        func main() {
            _ = f(\(zeros.joined(separator: ", ")))
        }
        """
}

private extension IRBody {
    /// The body, with `rewrite` applied to the value each of its statements computes.
    func rewritingComputedValues(_ rewrite: (Rvalue) -> Rvalue) -> IRBody {
        var body = self
        for block in body.blocks.indices {
            body.blocks[block].statements = body.blocks[block].statements.map { statement in
                guard case .compute(let destination, let value, let range) = statement else { return statement }
                return .compute(destination: destination, value: rewrite(value), range: range)
            }
        }
        return body
    }
}
