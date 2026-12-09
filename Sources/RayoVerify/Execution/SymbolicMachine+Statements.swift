internal import RayoCheckedProgram
internal import RayoIR
internal import RayoSource

/// Running a block's statements, and computing the values its operations make.
extension SymbolicMachine {
    /// Runs `statement` of `body` on `state`, `depth` calls deep.
    mutating func execute(
        _ statement: Statement, in state: inout PathState, of body: IRBody, depth: Int,
    ) throws(UnsupportedCode) {
        switch statement {
        case .compute(let destination, let operation, let range):
            let computed = try value(of: operation, at: range, in: &state, of: body, depth: depth)
            if let destination { try store(computed, at: destination.place, in: &state, at: destination.range) }

        // A declared local holds no value until a statement stores one.
        case .declare(let local):
            state.locals[local.index] = nil

        // An access finds its place where it begins, and reaches it until it ends.
        case .begin(let access, let reach):
            state.accesses[access] = try resolve(reach.place, in: state, at: reach.range)
        case .end(let access):
            state.accesses[access] = nil

        // A retired local is never read again, and what a value depends on, or another target reads, changes no value.
        case .retire, .depend, .otherTargetRead:
            break
        }
    }

    /// The value `operation` makes, which the source makes at `range`, adding a check for each way it can panic.
    private mutating func value(
        of operation: Rvalue, at range: SourceRange, in state: inout PathState, of body: IRBody, depth: Int,
    ) throws(UnsupportedCode) -> SymbolicValue {
        switch operation {
        case .operand(let operand):
            return try value(of: operand, in: state, of: body)

        case .unary(let op, let operand):
            let input = try value(of: operand, in: state, of: body).term
            return .scalar(unary(op, input, of: operand.type(in: body, types: program.types), at: range, in: &state))

        case .binary(let op, let left, let right):
            let leftTerm = try value(of: left, in: state, of: body).term
            let rightTerm = try value(of: right, in: state, of: body).term
            let type = left.type(in: body, types: program.types)
            return .scalar(binary(op, leftTerm, rightTerm, of: type, at: range, in: &state))

        case .call(let callee, let arguments):
            return try call(callee, passing: arguments, at: range, in: &state, of: body, depth: depth)

        case .array(let elements, _):
            var values: [SymbolicValue] = []
            for element in elements { values.append(try value(of: element, in: state, of: body)) }
            return .parts(values)

        case .filledArray(let element, let count):
            return .parts(Array(repeating: try value(of: element, in: state, of: body), count: count))

        // An index is the UInt itself, once a check rules out one past the array's elements.
        case .index(let operand, let count):
            let index = try value(of: operand, in: state, of: body).term
            let pastEnd = script.compare(.greaterEqual, index, .bits(Int128(count), width: index.sort.width), of: .uint)
            check(.indexOutOfRange, fails: pastEnd, at: range, in: &state)
            return .scalar(index)
        }
    }

    /// The value of `operand` where a run reaches `state`.
    mutating func value(
        of operand: Operand, in state: PathState, of body: IRBody,
    ) throws(UnsupportedCode) -> SymbolicValue {
        switch operand {
        case .constant(.integer(let value, let type)):
            .scalar(.bits(value, width: type.bitWidth))
        case .constant(.bool(let value)):
            .scalar(value ? .true : .false)
        case .read(let place, let range), .move(let place, let range):
            read(try resolve(place, in: state, at: range), in: state)
        }
    }

    /// The value `op` makes of `input`, of `type`, adding a check for its overflow.
    private mutating func unary(
        _ op: IRUnaryOperator, _ input: Term, of type: RayoType, at range: SourceRange, in state: inout PathState,
    ) -> Term {
        switch op {
        case .not:
            return script.not(input)
        // A negation is a subtraction from zero, which overflows where the subtraction would.
        case .negate:
            let negated = script.arithmetic(.subtract, .bits(0, width: input.sort.width), input, of: Self.scalar(type))
            for (reason, failure) in negated.failures { check(reason, fails: failure, at: range, in: &state) }
            return negated.value
        }
    }

    /// The value `op` makes of `left` and `right`, of `type`, adding a check for each way it can panic.
    private mutating func binary(
        _ op: IRBinaryOperator, _ left: Term, _ right: Term, of type: RayoType, at range: SourceRange,
        in state: inout PathState,
    ) -> Term {
        let function: ArithmeticFunction
        switch op {
        case .add: function = .add
        case .subtract: function = .subtract
        case .multiply: function = .multiply
        case .divide: function = .divide
        case .remainder: function = .remainder
        case .equal: return script.equal(left, right)
        case .notEqual: return script.not(script.equal(left, right))
        case .less: return script.compare(.less, left, right, of: Self.scalar(type))
        case .lessEqual: return script.compare(.lessEqual, left, right, of: Self.scalar(type))
        case .greater: return script.compare(.greater, left, right, of: Self.scalar(type))
        case .greaterEqual: return script.compare(.greaterEqual, left, right, of: Self.scalar(type))
        }

        let computed = script.arithmetic(function, left, right, of: Self.scalar(type))
        for (reason, failure) in computed.failures { check(reason, fails: failure, at: range, in: &state) }
        return computed.value
    }

    /// The scalar type that `type` is, which every operand of an operator has.
    static func scalar(_ type: RayoType) -> ScalarType {
        guard case .scalar(let scalar) = type else { preconditionFailure("the IR applies an operator to \(type)") }
        return scalar
    }
}
