import RayoLLVM
import RayoCheckedProgram
import Testing

/// Each operator here is written on the parameters of a function of its own, which the test calls in its own process.
/// A whole program would pass its operators literals from its entry point, which a release build's optimiser folds
/// before the emitted instructions run.
@Suite("Operators on Int and Bool values")
struct OperatorTests {
    @Test(arguments: [
        ("+", 7, -5, 2), ("-", 7, -5, 12), ("*", 7, -5, -35),
    ] as [(String, Int64, Int64, Int64)], Build.allCases)
    func `'+', '-' and '*' compute what they name, in every build`(
        operation: (String, Int64, Int64, Int64), build: Build,
    ) throws {
        let (op, left, right, result) = operation
        #expect(try outcome(of: op, left, right, in: build) == .int(result))
    }

    @Test(arguments: [
        ("+", .max, 1, .min),
        ("-", .min, 1, .max),
        ("*", 1 << 62, 2, .min),
    ] as [(String, Int64, Int64, Int64)])
    func `an overflowing '+', '-' or '*' panics where overflow is checked, and wraps where it isn't`(
        op: String, left: Int64, right: Int64, wrapped: Int64,
    ) throws {
        #expect(try outcome(of: op, left, right, in: .debug) == .panics("integer overflow"))
        #expect(try outcome(of: op, left, right, in: .release) == .int(wrapped))
    }

    @Test(arguments: [
        ("+", .max, 1, .min),
        ("-", .min, 1, .max),
        ("*", 1 << 62, 2, .min),
        ("/", .min, -1, .min),
    ] as [(String, Int64, Int64, Int64)], Build.allCases)
    func `wrapping arithmetic wraps on overflow, in every build`(
        operation: (String, Int64, Int64, Int64), build: Build,
    ) throws {
        let (op, left, right, wrapped) = operation
        #expect(try wrappingOutcome(of: op, left, right, in: build) == .int(wrapped))
    }

    @Test(arguments: Build.allCases)
    func `a wrapping '/' still panics on a zero divisor, in every build`(build: Build) throws {
        #expect(try wrappingOutcome(of: "/", 1, 0, in: build) == .panics("division by zero"))
    }

    @Test(arguments: Build.allCases)
    func `wrapping negation wraps Int.min to itself, in every build`(build: Build) throws {
        #expect(try wrappingOutcome(of: "-", .min, in: build) == .int(.min))
    }

    @Test(arguments: Build.allCases)
    func `'-' negates an Int, in every build`(build: Build) throws {
        #expect(try outcome(of: "-", 5, in: build) == .int(-5))
    }

    @Test func `negating Int.min panics where overflow is checked, and wraps to Int.min where it isn't`() throws {
        #expect(try outcome(of: "-", .min, in: .debug) == .panics("integer overflow"))
        #expect(try outcome(of: "-", .min, in: .release) == .int(.min))
    }

    @Test(arguments: [
        (7, 2, 3), (-7, 2, -3), (7, -2, -3), (-7, -2, 3), (5, -1, -5), (.max, -1, -.max),
        (.min, 2, -4_611_686_018_427_387_904),
    ] as [(Int64, Int64, Int64)], Build.allCases)
    func `'/' rounds toward zero, in every build`(operands: (Int64, Int64, Int64), build: Build) throws {
        let (left, right, quotient) = operands
        #expect(try outcome(of: "/", left, right, in: build) == .int(quotient))
    }

    @Test func `Int.min / -1 panics where overflow is checked, and wraps to Int.min where it isn't`() throws {
        #expect(try outcome(of: "/", .min, -1, in: .debug) == .panics("integer overflow"))
        #expect(try outcome(of: "/", .min, -1, in: .release) == .int(.min))
    }

    @Test(arguments: [
        (7, 3, 1), (-7, 3, -1), (7, -3, 1), (-7, -3, -1), (7, -1, 0), (.min, -1, 0), (.min, 3, -2),
    ] as [(Int64, Int64, Int64)], Build.allCases)
    func `'%' takes the dividend's sign, and a remainder by -1 is 0, Int.min's too, in every build`(
        operands: (Int64, Int64, Int64), build: Build,
    ) throws {
        let (left, right, remainder) = operands
        #expect(try outcome(of: "%", left, right, in: build) == .int(remainder))
    }

    @Test(arguments: [("/", "division by zero"), ("%", "remainder by zero")], Build.allCases)
    func `'/' and '%' by zero panic in every build`(operation: (String, String), build: Build) throws {
        let (op, reason) = operation
        #expect(try outcome(of: op, 7, 0, in: build) == .panics(reason))
    }

    @Test(arguments: [
        ("==", [false, true, false]),
        ("!=", [true, false, true]),
        ("<", [true, false, false]),
        ("<=", [true, true, false]),
        (">", [false, false, true]),
        (">=", [false, true, true]),
    ])
    func `a comparison of two Ints orders them as signed`(op: String, againstZero: [Bool]) throws {
        // Each operator compares -1, 0 and 1 against 0, which a comparison of unsigned values would get wrong.
        for (left, expected) in zip([-1, 0, 1] as [Int64], againstZero) {
            #expect(try outcome(of: op, left, 0, in: .debug) == .bool(expected))
        }
    }

    @Test(arguments: [
        (true, true, true), (true, false, false), (false, true, false), (false, false, true),
    ])
    func `'==' and '!=' compare two Bools`(left: Bool, right: Bool, equal: Bool) throws {
        #expect(try outcome(of: "==", left, right) == .bool(equal))
        #expect(try outcome(of: "!=", left, right) == .bool(!equal))
    }

    @Test(arguments: [(true, false), (false, true)])
    func `'!' inverts a Bool`(operand: Bool, inverted: Bool) throws {
        #expect(try outcome(of: "!", operand) == .bool(inverted))
    }
}

/// Operators keep the results Rayo gives them, and their panics, through a release build's optimiser, which may
/// take an operation whose result LLVM leaves undefined never to happen, and would then give each expression
/// another result.
@Suite("Operators optimised as a release build is")
struct OptimizedOperatorTests {
    @Test func `Int.max + 1 wraps below Int.max`() throws {
        #expect(try releaseOutcome(of: .max, "a + 1 < a") == .bool(true))
    }

    @Test func `Int.min - 1 wraps above Int.min`() throws {
        #expect(try releaseOutcome(of: .min, "a - 1 > a") == .bool(true))
    }

    @Test func `Int.min * 2 wraps to 0`() throws {
        #expect(try releaseOutcome(of: .min, "a * 2 == 0") == .bool(true))
    }

    @Test func `negating Int.min wraps to Int.min`() throws {
        #expect(try releaseOutcome(of: .min, "-a == a") == .bool(true))
    }

    @Test func `Int.min / -1 wraps to Int.min, where the optimiser knows the divisor`() throws {
        #expect(try releaseOutcome(of: .min, "a / -1 == a") == .bool(true))
    }

    @Test func `7 / 2 rounds to 3, the quotient of a division with a remainder`() throws {
        #expect(try releaseOutcome(of: 7, "a / 2 == 3") == .bool(true))
    }

    @Test(arguments: [("/", .min), ("%", 0)] as [(String, Int64)])
    func `Int.min / -1 and Int.min % -1 never reach the results LLVM leaves undefined`(
        op: String, result: Int64,
    ) throws {
        // The optimiser computes the operation on the constants itself, and finds where LLVM leaves its result
        // undefined, whatever the host's hardware does with it.
        #expect(try folding(of: op, .min, -1) == .defined(result))
    }
}

@Suite("Operators on UInt values, and conversions between integer types")
struct UIntOperatorTests {
    @Test(arguments: [
        ("+", 7, 5, 12), ("-", .max, 1, .max - 1), ("*", 1 << 62, 2, 1 << 63), ("/", .max, 2, .max / 2),
        ("%", .max, 10, 5),
    ] as [(String, UInt64, UInt64, UInt64)], Build.allCases)
    func `arithmetic on UInts computes what it names, above Int.max too, in every build`(
        operation: (String, UInt64, UInt64, UInt64), build: Build,
    ) throws {
        let (op, left, right, result) = operation
        #expect(try unsignedOutcome(of: op, left, right, in: build) == .uint(result))
    }

    @Test(arguments: [
        ("+", .max, 1, 0), ("-", 0, 1, .max), ("*", 1 << 63, 2, 0),
    ] as [(String, UInt64, UInt64, UInt64)])
    func `an overflowing UInt '+', '-' or '*' panics where overflow is checked, and wraps where it isn't`(
        op: String, left: UInt64, right: UInt64, wrapped: UInt64,
    ) throws {
        #expect(try unsignedOutcome(of: op, left, right, in: .debug) == .panics("integer overflow"))
        #expect(try unsignedOutcome(of: op, left, right, in: .release) == .uint(wrapped))
    }

    @Test(arguments: [("/", "division by zero"), ("%", "remainder by zero")], Build.allCases)
    func `UInt '/' and '%' by zero panic in every build`(operation: (String, String), build: Build) throws {
        let (op, reason) = operation
        #expect(try unsignedOutcome(of: op, 7, 0, in: build) == .panics(reason))
    }

    @Test(arguments: [
        ("==", [false, true, false]),
        ("!=", [true, false, true]),
        ("<", [true, false, false]),
        ("<=", [true, true, false]),
        (">", [false, false, true]),
        (">=", [false, true, true]),
    ])
    func `a comparison of two UInts orders them as unsigned`(op: String, againstMiddle: [Bool]) throws {
        // Each operator compares a value below, at and above 1 << 63 with it, which a signed comparison would get
        // wrong, since it reads 1 << 63 as Int.min.
        let middle: UInt64 = 1 << 63
        for (left, expected) in zip([1, middle, .max] as [UInt64], againstMiddle) {
            #expect(try unsignedOutcome(of: op, left, middle, in: .debug) == .bool(expected))
        }
    }

    @Test(arguments: [
        (.int, .uint, .max, .uint(UInt64(Int64.max))), (.int, .uint, 0, .uint(0)), (.uint, .int, .max, .int(.max)),
    ] as [(ScalarType, ScalarType, Int64, OperatorOutcome)], Build.allCases)
    func `a conversion keeps a value that both Int and UInt hold, in every build`(
        conversion: (ScalarType, ScalarType, Int64, OperatorOutcome), build: Build,
    ) throws {
        let (source, target, value, kept) = conversion
        #expect(try conversionOutcome(of: value, from: source, to: target, in: build) == kept)
    }

    @Test(arguments: [
        (.int, .uint, -1, .uint(.max)), (.uint, .int, .min, .int(.min)),
    ] as [(ScalarType, ScalarType, Int64, OperatorOutcome)])
    func `a conversion of a value the other type can't hold panics where overflow is checked, and keeps its bits`(
        source: ScalarType, target: ScalarType, bits: Int64, kept: OperatorOutcome,
    ) throws {
        #expect(try conversionOutcome(of: bits, from: source, to: target, in: .debug) == .panics("integer overflow"))
        #expect(try conversionOutcome(of: bits, from: source, to: target, in: .release) == kept)
    }

    @Test(arguments: [
        (ScalarType.int, .int8, 127, 127), (.int, .int8, -128, -128), (.int8, .int, -5, -5), (.uint8, .int, 200, 200),
        (.int16, .uint8, 255, 255), (.int64, .int, -1, -1),
    ] as [(ScalarType, ScalarType, Int64, Int64)], Build.allCases)
    func `a conversion between integers of different widths keeps a value that both hold, in every build`(
        conversion: (ScalarType, ScalarType, Int64, Int64), build: Build,
    ) throws {
        let (source, target, value, kept) = conversion
        let expected: OperatorOutcome = target.isSigned ? .int(kept) : .uint(UInt64(bitPattern: kept))
        #expect(try conversionOutcome(of: value, from: source, to: target, in: build) == expected)
    }

    @Test(arguments: [
        (ScalarType.int, .int8, 128, -128), (.int, .int8, -129, 127), (.uint, .int8, 300, 44), (.int16, .uint8, 256, 0),
        (.int8, .uint, -1, -1), (.uint8, .int8, 200, -56),
    ] as [(ScalarType, ScalarType, Int64, Int64)])
    func `a conversion between integers of different widths panics where overflow is checked, and keeps low bits`(
        conversion: (ScalarType, ScalarType, Int64, Int64),
    ) throws {
        let (source, target, value, bits) = conversion
        let kept: OperatorOutcome = target.isSigned ? .int(bits) : .uint(UInt64(bitPattern: bits))
        #expect(try conversionOutcome(of: value, from: source, to: target, in: .debug) == .panics("integer overflow"))
        #expect(try conversionOutcome(of: value, from: source, to: target, in: .release) == kept)
    }
}
