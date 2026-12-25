import RayoCheckedModule
import RayoLLVM
import Testing

/// Each conversion here is written on the parameter of a function, so that its instructions run in a release build too.
@Suite("Conversions of floats")
struct FloatConversionTests {
    @Test(arguments: Ends.all, Build.allCases)
    private func `a float converts to the integer it rounds to toward zero, up to each end of the type`(
        ends: Ends,
        build: Build,
    ) throws {
        for value in [ends.accepted.lowerBound, ends.accepted.upperBound, 2.75, 0, -0.0] {
            let integer = Int128(value)
            let expected = ends.integer.isSigned ? OperatorOutcome.int(Int64(integer)) : .uint(UInt64(integer))
            #expect(try ends.outcome(of: value, in: build) == expected)
        }
    }

    @Test(arguments: Ends.all, Build.allCases)
    private func `the first float past each end of an integer type panics, and so does an infinity, in every build`(
        ends: Ends,
        build: Build,
    ) throws {
        for value in ends.refused + [.infinity, -.infinity] {
            #expect(try ends.outcome(of: value, in: build) == .panics("float to integer conversion out of range"))
        }
    }

    @Test(arguments: Ends.all, Build.allCases)
    private func `a NaN converts to no integer, and panics in every build`(ends: Ends, build: Build) throws {
        for value in [Double.nan, -Double.nan] {
            #expect(try ends.outcome(of: value, in: build) == .panics("float to integer conversion of NaN"))
        }
    }

    @Test(arguments: Build.allCases)
    func `a signed integer converts to the nearest float, or to the even one of two as near`(build: Build) throws {
        for value in [0, -1, 16_777_217, 16_777_219, -16_777_219, 9_007_199_254_740_993, .max, .min] as [Int64] {
            let float = try conversionOutcome(of: value, from: .int, to: .float, in: build)
            #expect(float == .float(bits: UInt64(Float(value).bitPattern)))
            let double = try conversionOutcome(of: value, from: .int, to: .double, in: build)
            #expect(double == .float(bits: Double(value).bitPattern))
        }
    }

    @Test(arguments: Build.allCases)
    func `an unsigned integer converts by its value, a top bit and all`(build: Build) throws {
        // The third lies just above halfway between two Floats, by its lowest bit alone.
        for value in [16_777_217, .max, 0x8000_0080_0000_0001, 1 << 63] as [UInt64] {
            let bits = Int64(bitPattern: value)
            let float = try conversionOutcome(of: bits, from: .uint, to: .float, in: build)
            #expect(float == .float(bits: UInt64(Float(value).bitPattern)))
            let double = try conversionOutcome(of: bits, from: .uint, to: .double, in: build)
            #expect(double == .float(bits: Double(value).bitPattern))
        }
    }

    @Test(arguments: ScalarType.prelude.filter(\.isInteger), Build.allCases)
    func `an integer of every width converts to a float by its sign`(type: ScalarType, build: Build) throws {
        // The bits of -2, or of the type's greatest value but one.
        let value = type.isSigned ? -2 : Double(type.literalRange!.upperBound - 1)
        #expect(try conversionOutcome(of: -2, from: type, to: .double, in: build) == .float(value, of: .double))
        #expect(try conversionOutcome(of: -2, from: type, to: .float, in: build) == .float(value, of: .float))
    }

    @Test(arguments: [0.1, -0.0, 1e39, -1e39, 1e-46, 3.4028235e38, .infinity], Build.allCases)
    func `a Double rounds to a Float, to an infinity past its range`(value: Double, build: Build) throws {
        let outcome = try outcome(of: "Float(a)", onFloats: [value], of: .double, giving: .float, in: build)
        #expect(outcome == .float(bits: UInt64(Float(value).bitPattern)))
    }

    @Test(arguments: [
        0.1, -0.0, .leastNonzeroMagnitude, .greatestFiniteMagnitude, -.infinity,
    ] as [Float], Build.allCases)
    func `a Float keeps its value as a Double`(value: Float, build: Build) throws {
        let operand = Double(value)
        let outcome = try outcome(of: "Double(a)", onFloats: [operand], of: .float, giving: .double, in: build)
        #expect(outcome == .float(operand, of: .double))
    }
}

/// A conversion from a float type to an integer type, and the floats at each end of the ones it takes, which the test
/// finds by stepping between Swift's own floats.
private struct Ends: Sendable, CustomTestStringConvertible {
    let float: ScalarType
    let integer: ScalarType
    /// The least and the greatest float whose integer part the integer type holds.
    let accepted: ClosedRange<Double>
    /// The floats just past each end.
    let refused: [Double]

    var testDescription: String { "\(integer)(_: \(float))" }

    static let all = ScalarType.prelude.filter(\.isInteger).flatMap {
        [Ends(of: $0, as: .float, holding: Float.self), Ends(of: $0, as: .double, holding: Double.self)]
    }

    private init<Number: BinaryFloatingPoint>(of integer: ScalarType, as float: ScalarType, holding _: Number.Type) {
        // Step from each limit to the nearest float whose integer part is one that the integer type holds.
        let values = integer.literalRange!
        let end = Number(values.upperBound + 1)
        let start = Number(exactly: values.lowerBound - 1)?.nextUp ?? Number(values.lowerBound)

        // The floats beside them are the first that it doesn't take.
        self.float = float
        self.integer = integer
        accepted = Double(start)...Double(end.nextDown)
        refused = [Double(start.nextDown), Double(end)]
    }

    /// What converting `value`, one that the float type holds, comes to in this process, emitted as `build` does.
    func outcome(of value: Double, in build: Build) throws -> OperatorOutcome {
        try RayoLLVMTests.outcome(of: "\(integer)(a)", onFloats: [value], of: float, giving: integer, in: build)
    }
}
