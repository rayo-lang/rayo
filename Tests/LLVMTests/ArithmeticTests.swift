import LLVM
import Testing

/// A builder's operation on two integers of one width, named as LLVM IR writes its instruction.
enum Operation: String, CaseIterable, Sendable {
    case add
    case sub
    case mul
    case sdiv
    case srem
    case udiv
    case urem

    case and
    case or
    case xor

    /// Builds the operation on `left` and `right` with `builder`.
    func build(
        with builder: borrowing Builder,
        _ left: borrowing IntValue,
        _ right: borrowing IntValue,
    ) -> IntValue {
        switch self {
        case .add:
            builder.add(left, right)
        case .sub:
            builder.subtract(left, right)
        case .mul:
            builder.multiply(left, right)
        case .sdiv:
            builder.signedDivide(left, right)
        case .srem:
            builder.signedRemainder(left, right)
        case .udiv:
            builder.unsignedDivide(left, right)
        case .urem:
            builder.unsignedRemainder(left, right)
        case .and:
            builder.and(left, right)
        case .or:
            builder.or(left, right)
        case .xor:
            builder.xor(left, right)
        }
    }
}

struct ArithmeticTests {
    @Test(arguments: Operation.allCases)
    func `an operation on two integers of one width builds LLVM's instruction for it`(operation: Operation) throws {
        // Build a function that returns the operation on its two parameters.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64, bench.int64])
        let left = parameter(0, of: function)
        let right = parameter(1, of: function)
        bench.builder.return(operation.build(with: bench.builder, left, right))

        // Its body is the instruction and its return.
        try bench.module.verify()
        #expect(function.text == """
            define i64 @f(i64 %0, i64 %1) {
            entry:
              %2 = \(operation.rawValue) i64 %0, %1
              ret i64 %2
            }

            """)
    }

    @Test func `an operation on floats builds LLVM's instruction for it, with no flag that lets it change`() throws {
        // Build a function that goes through each operation on its two parameters.
        let bench = Workbench()
        let double = bench.context.typeMaker.doubleType
        let function = bench.function(named: "f", returning: double, taking: [double, double])
        let left = try #require(FloatValue(function.parameter(at: 0)))
        let right = try #require(FloatValue(function.parameter(at: 1)))
        let sum = bench.builder.add(left, right)
        let difference = bench.builder.subtract(sum, right)
        let product = bench.builder.multiply(difference, right)
        let quotient = bench.builder.divide(product, right)
        bench.builder.return(bench.builder.negate(quotient))

        // Each is one instruction.
        try bench.module.verify()
        #expect(function.text.contains("""
              %2 = fadd double %0, %1
              %3 = fsub double %2, %1
              %4 = fmul double %3, %1
              %5 = fdiv double %4, %1
              %6 = fneg double %5
              ret double %6
            """))
    }

    @Test(arguments: [
        (FloatPredicate.equal, "oeq"), (.notEqual, "une"), (.less, "olt"), (.lessEqual, "ole"), (.greater, "ogt"),
        (.greaterEqual, "oge"),
    ])
    func `a comparison with a NaN holds only for 'not equal', by LLVM's fcmp`(
        predicate: FloatPredicate,
        written: String,
    ) throws {
        // Build a function that returns the comparison of its two parameters.
        let bench = Workbench()
        let float = bench.context.typeMaker.floatType
        let function = bench.function(named: "f", returning: bench.bool, taking: [float, float])
        let left = try #require(FloatValue(function.parameter(at: 0)))
        let right = try #require(FloatValue(function.parameter(at: 1)))
        bench.builder.return(bench.builder.compare(predicate, left, right))

        // The comparison is one instruction, written with the predicate's name.
        try bench.module.verify()
        #expect(function.text.contains("%2 = fcmp \(written) float %0, %1\n"))
    }

    @Test func `only a value of a float type is a float`() {
        let bench = Workbench()
        #expect(FloatValue(bench.int64.constant(1)) == nil)
        #expect(FloatValue(bench.context.typeMaker.floatType.constant(1)) != nil)
        #expect(FloatValue(bench.context.typeMaker.doubleType.constant(1)) != nil)
    }

    @Test(arguments: [
        (IntegerPredicate.equal, "eq"), (.notEqual, "ne"), (.signedLess, "slt"), (.signedLessEqual, "sle"),
        (.signedGreater, "sgt"), (.signedGreaterEqual, "sge"), (.unsignedLess, "ult"), (.unsignedLessEqual, "ule"),
        (.unsignedGreater, "ugt"), (.unsignedGreaterEqual, "uge"),
    ])
    func `a comparison of two integers builds LLVM's icmp, which gives an i1`(
        predicate: IntegerPredicate,
        written: String,
    ) throws {
        // Build a function that returns the comparison of its two parameters.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.bool, taking: [bench.int64, bench.int64])
        let left = parameter(0, of: function)
        let right = parameter(1, of: function)
        bench.builder.return(bench.builder.compare(predicate, left, right))

        // The comparison is one instruction, written with the predicate's name.
        try bench.module.verify()
        #expect(function.text.contains("%2 = icmp \(written) i64 %0, %1\n"))
    }

    @Test func `a select picks between two integers on an i1`() throws {
        // Build a function whose first parameter picks which of the others it returns.
        let bench = Workbench()
        let function = bench.function(
            named: "f",
            returning: bench.int64,
            taking: [bench.bool, bench.int64, bench.int64],
        )
        let condition = try #require(Condition(function.parameter(at: 0)))
        let then = parameter(1, of: function)
        let otherwise = parameter(2, of: function)
        bench.builder.return(bench.builder.select(condition, then, otherwise))

        // The pick is one instruction.
        try bench.module.verify()
        #expect(function.text.contains("%3 = select i1 %0, i64 %1, i64 %2\n"))
    }

    @Test func `two conditions join into one that holds where both do, or where either does`() throws {
        // Build a function that joins two comparisons in both ways, and picks between them.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64, bench.int64])
        let left = parameter(0, of: function)
        let right = parameter(1, of: function)
        let isLess = bench.builder.compare(.signedLess, left, right)
        let isZero = bench.builder.compare(.equal, left, bench.int64.constant(0))
        let both = bench.builder.and(isLess, isZero)
        let either = bench.builder.or(both, isLess)
        bench.builder.return(bench.builder.select(either, left, right))

        // Each join is one instruction, whose result is a condition again.
        try bench.module.verify()
        #expect(function.text.contains("""
              %2 = icmp slt i64 %0, %1
              %3 = icmp eq i64 %0, 0
              %4 = and i1 %2, %3
              %5 = or i1 %4, %2
              %6 = select i1 %5, i64 %0, i64 %1
            """))
    }

    @Test func `a constant holds the low bits of its value, sign-extended in LLVM IR`() throws {
        // Build a function that returns the sum of two constants.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64)
        let minusOne = bench.int64.constant(-1)
        let greatest = bench.int64.constant(Int128(Int64.max))
        bench.builder.return(bench.builder.add(minusOne, greatest))

        // LLVM writes a constant as a signed value, or an i1 as `true` or `false`, and works out the sum as it
        // builds it.
        try bench.module.verify()
        #expect(minusOne.anyValue.text == "i64 -1")
        #expect(bench.bool.constant(1).anyValue.text == "i1 true")
        #expect(function.text.contains("ret i64 9223372036854775806"))
    }

    @Test func `an integer constant gives its value, sign-extended, and a value that is no constant none`() {
        // Make a function for its parameter, a value that is no constant.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64])

        // Only the constants give a value.
        #expect(bench.int64.constant(-5).constantValue == -5)
        #expect(bench.bool.constant(1).constantValue == -1)
        #expect(parameter(0, of: function).constantValue == nil)
    }

    @Test func `an integer constant gives its value up to a width of 64 bits, and none past it`() {
        // Make a type one bit wider than the value a constant can give.
        let bench = Workbench()
        let int65 = bench.context.typeMaker.integerType(bitWidth: 65)

        // Only the one of 64 bits gives a value.
        #expect(bench.int64.constant(Int128(Int64.min)).constantValue == .min)
        #expect(int65.constant(1).constantValue == nil)
    }

    @Test func `an integer truncates to a narrower width, and zero-extends to a wider one`() throws {
        // Build a function that keeps its parameter's low bit.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64])
        let low = bench.builder.truncate(parameter(0, of: function), to: bench.bool)
        bench.builder.return(bench.builder.zeroExtend(low, to: bench.int64))

        // Each conversion is one instruction.
        try bench.module.verify()
        #expect(function.text.contains("""
              %1 = trunc i64 %0 to i1
              %2 = zext i1 %1 to i64
              ret i64 %2
            """))
    }

    @Test func `operations on two 32-bit integers build instructions of 32 bits`() throws {
        // Build a function that adds, multiplies and compares two integers.
        let bench = Workbench()
        let int32 = bench.context.typeMaker.integerType(bitWidth: 32)
        let function = bench.function(named: "f", returning: bench.bool, taking: [int32, int32])
        let left = try #require(IntValue(function.parameter(at: 0)))
        let right = try #require(IntValue(function.parameter(at: 1)))
        let sum = bench.builder.add(left, int32.constant(-1))
        let product = bench.builder.multiply(sum, right)
        bench.builder.return(bench.builder.compare(.signedLess, product, right))

        // Each instruction works in the integers' width.
        try bench.module.verify()
        #expect(function.text.contains("""
              %2 = add i32 %0, -1
              %3 = mul i32 %2, %1
              %4 = icmp slt i32 %3, %1
            """))
    }

    @Test func `a constant is up to 128 bits wide, and holds the low bits of its value`() {
        // Make a type wider than a word, and one that can't hold its value as a signed integer.
        let bench = Workbench()
        let int128 = bench.context.typeMaker.integerType(bitWidth: 128)
        let int8 = bench.context.typeMaker.integerType(bitWidth: 8)

        // The wide constants keep every bit, and the narrow one its low eight.
        #expect(int128.constant(Int128(1) << 100).anyValue.text == "i128 1267650600228229401496703205376")
        #expect(int128.constant(-1).anyValue.text == "i128 -1")
        #expect(int8.constant(200).anyValue.text == "i8 -56")
    }

    @Test func `a truncated integer extends with zeros or its sign`() throws {
        // Build a function that extends its parameter's low half-word in both ways.
        let bench = Workbench()
        let int16 = bench.context.typeMaker.integerType(bitWidth: 16)
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64])
        let low = bench.builder.truncate(parameter(0, of: function), to: int16)
        let signed = bench.builder.signExtend(low, to: bench.int64)
        bench.builder.return(bench.builder.or(signed, bench.builder.zeroExtend(low, to: bench.int64)))

        // Each conversion is one instruction.
        try bench.module.verify()
        #expect(function.text.contains("""
              %1 = trunc i64 %0 to i16
              %2 = sext i16 %1 to i64
              %3 = zext i16 %1 to i64
              %4 = or i64 %2, %3
            """))
    }

    @Test func `a number converts to and from a float by its sign`() throws {
        // Build a function that takes its parameter to a float and back, as a signed and as an unsigned integer.
        let bench = Workbench()
        let float = bench.context.typeMaker.floatType
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.int64])
        let signed = bench.builder.convertSigned(parameter(0, of: function), to: float)
        let whole = bench.builder.roundToSigned(signed, to: bench.int64)
        let unsigned = bench.builder.convertUnsigned(whole, to: float)
        bench.builder.return(bench.builder.roundToUnsigned(unsigned, to: bench.int64))

        // Each conversion is one instruction.
        try bench.module.verify()
        #expect(function.text.contains("""
              %1 = sitofp i64 %0 to float
              %2 = fptosi float %1 to i64
              %3 = uitofp i64 %2 to float
              %4 = fptoui float %3 to i64
            """))
    }

    @Test func `a float extends to a wider type and truncates to a narrower one`() throws {
        // Build a function that takes its parameter to a double and back.
        let bench = Workbench()
        let types = bench.context.typeMaker
        let function = bench.function(named: "f", returning: types.floatType, taking: [types.floatType])
        let value = try #require(FloatValue(function.parameter(at: 0)))
        let wide = bench.builder.extend(value, to: types.doubleType)
        bench.builder.return(bench.builder.truncate(wide, to: types.floatType))

        // Each conversion is one instruction.
        try bench.module.verify()
        #expect(function.text.contains("""
              %1 = fpext float %0 to double
              %2 = fptrunc double %1 to float
            """))
    }

    @Test func `a float neither extends nor truncates to a type of its own width`() async {
        await #expect(processExitsWith: .failure) {
            let bench = Workbench()
            let float = bench.context.typeMaker.floatType
            _ = bench.function(named: "f", returning: float, taking: [])
            _ = bench.builder.extend(float.constant(1), to: float)
        }
        await #expect(processExitsWith: .failure) {
            let bench = Workbench()
            let float = bench.context.typeMaker.floatType
            _ = bench.function(named: "f", returning: float, taking: [])
            _ = bench.builder.truncate(float.constant(1), to: float)
        }
    }
}
