import RayoCheckedModule
import RayoLLVM
import Testing

private let types: [ScalarType] = [.float, .double]

/// Each float type in each build.
private let settings = types.flatMap { type in Build.allCases.map { (type: type, build: $0) } }

/// Each operator here is written on the parameters of a function, so that its instructions run in a release build too.
@Suite("Operators on floats")
struct FloatOperatorTests {
    @Test(arguments: [
        ("a + b", 1.5, 0.25, 1.75), ("a - b", 1.5, 0.25, 1.25), ("a * b", 1.5, -0.25, -0.375), ("a / b", 3, -8, -0.375),
        ("-a + b", 1.5, 0.25, -1.25),
    ] as [(String, Double, Double, Double)], settings)
    func `arithmetic computes what its operator names`(
        operation: (expression: String, left: Double, right: Double, result: Double),
        setting: (type: ScalarType, build: Build),
    ) throws {
        let (type, build) = setting
        let operands = [operation.left, operation.right]
        let outcome = try outcome(of: operation.expression, onFloats: operands, of: type, giving: type, in: build)
        #expect(outcome == .float(operation.result, of: type))
    }

    @Test(arguments: types, Build.allCases)
    func `arithmetic rounds each operation to the nearest float of its type`(type: ScalarType, build: Build) throws {
        // One third has no end in binary. Swift rounds each division to the type it is written on.
        let third = type == .float ? Double(1 / 3 as Float) : 1 / 3
        let quotient = try outcome(of: "a / b", onFloats: [1, 3], of: type, giving: type, in: build)
        #expect(quotient == .float(third, of: type))

        // One more than the first integer that has no float after it is lost, whatever the optimiser does.
        let whole = type == .float ? 16_777_216.0 : 9_007_199_254_740_992
        let lost = try outcome(of: "a + b - a", onFloats: [whole, 1], of: type, giving: type, in: build)
        #expect(lost == .float(0, of: type))
    }

    @Test(arguments: Build.allCases)
    func `a multiply and an add are two roundings`(build: Build) throws {
        // Rounded once, the difference would be 2 to the power of -54.
        let operands = [134_217_729.0 / 134_217_728, 67_108_865.0 / 67_108_864]
        let difference = try outcome(of: "a * a - b", onFloats: operands, of: .double, giving: .double, in: build)
        #expect(difference == .float(bits: 0))
    }

    @Test(arguments: [(0, -0.0), (-0.0, 0), (2.5, -2.5), (.infinity, -.infinity)], settings)
    func `'-' flips the sign, a zero's too`(
        operand: (value: Double, negated: Double),
        setting: (type: ScalarType, build: Build),
    ) throws {
        let (type, build) = setting
        let outcome = try outcome(of: "-a", onFloats: [operand.value], of: type, giving: type, in: build)
        #expect(outcome == .float(operand.negated, of: type))
    }

    @Test(arguments: [(1, Double.infinity), (-1, -Double.infinity)], settings)
    func `dividing by 0 gives an infinity`(
        operand: (value: Double, quotient: Double),
        setting: (type: ScalarType, build: Build),
    ) throws {
        let (type, build) = setting
        let outcome = try outcome(of: "a / b", onFloats: [operand.value, 0], of: type, giving: type, in: build)
        #expect(outcome == .float(operand.quotient, of: type))
    }

    @Test(arguments: types, Build.allCases)
    func `dividing 0 by 0 gives a NaN`(type: ScalarType, build: Build) throws {
        #expect(try outcome(of: "a / b != a / b", onFloats: [0, 0], of: type, giving: .bool, in: build) == .bool(true))
    }

    @Test(arguments: [
        ("==", [false, true, false, false]), ("!=", [true, false, true, true]), ("<", [true, false, false, false]),
        ("<=", [true, true, false, false]), (">", [false, false, true, false]), (">=", [false, true, true, false]),
    ], settings)
    func `a comparison orders its operands, and only '!=' holds with a NaN`(
        comparison: (op: String, results: [Bool]),
        setting: (type: ScalarType, build: Build),
    ) throws {
        let (type, build) = setting
        // The results are for a left operand that is less, equal, greater and a NaN.
        for (left, result) in zip([-1.5, 0.25, 2, .nan], comparison.results) {
            let expression = "a \(comparison.op) b"
            let outcome = try outcome(of: expression, onFloats: [left, 0.25], of: type, giving: .bool, in: build)
            #expect(outcome == .bool(result))
        }
    }

    @Test(arguments: ["==", "!=", "<", "<=", ">", ">="], Build.allCases)
    func `a NaN beside itself, and two zeros of either sign`(op: String, build: Build) throws {
        // A NaN isn't equal to itself, and the two zeros are equal.
        for type in types {
            let nans = try outcome(of: "a \(op) a", onFloats: [.nan], of: type, giving: .bool, in: build)
            #expect(nans == .bool(op == "!="))
            let zeros = try outcome(of: "a \(op) b", onFloats: [-0.0, 0], of: type, giving: .bool, in: build)
            #expect(zeros == .bool(["==", "<=", ">="].contains(op)))
        }
    }

    @Test(arguments: [
        (ScalarType.float, Double(Float.leastNormalMagnitude)), (.double, Double.leastNormalMagnitude),
    ], Build.allCases)
    func `a subnormal isn't flushed to 0`(least: (type: ScalarType, value: Double), build: Build) throws {
        let (type, value) = least
        let half = try outcome(of: "a / b", onFloats: [value, 2], of: type, giving: type, in: build)
        #expect(half == .float(value / 2, of: type))
        let whole = try outcome(of: "a / b * b", onFloats: [value, 2], of: type, giving: type, in: build)
        #expect(whole == .float(value, of: type))
    }
}
