/// Folding the functions of bit vectors whose arguments are all literals, so a value the program computes from
/// constants alone, such as a loop's counter, stays a constant: a branch on it then takes one way, a loop it counts
/// unrolls exactly as many times as it runs, and an index it gives picks its element directly.
extension SMTScript {
    /// The literal that `function` gives on `arguments`, where each is a literal and the function is one that folds,
    /// or nil otherwise.
    static func folded(_ function: String, _ arguments: [Term], giving sort: Sort) -> Term? {
        let values = arguments.compactMap(\.literalBits)
        guard values.count == arguments.count, let first = values.first else { return nil }
        let width = arguments[0].sort.width

        if let resized = resized(first, from: width, by: function, giving: sort) { return resized }
        guard values.count == 2 else { return nil }
        let second = values[1]

        // Each function computes on the bits, read as signed where its name says so.
        let signed = (Self.signedValue(first, width: width), Self.signedValue(second, width: width))
        switch function {
        case "bvadd": return .literal(first &+ second, width: width)
        case "bvsub": return .literal(first &- second, width: width)
        case "bvmul": return .literal(first &* second, width: width)
        case "bvudiv": return second == 0 ? .literal(~0, width: width) : .literal(first / second, width: width)
        case "bvurem": return second == 0 ? .literal(first, width: width) : .literal(first % second, width: width)
        case "bvsdiv" where second != 0 && width <= 64: return .bits(signed.0 / signed.1, width: width)
        case "bvsrem" where second != 0 && width <= 64: return .bits(signed.0 % signed.1, width: width)
        case "=": return first == second ? .true : .false
        case "bvult": return Self.truth(first < second)
        case "bvule": return Self.truth(first <= second)
        case "bvugt": return Self.truth(first > second)
        case "bvuge": return Self.truth(first >= second)
        case "bvslt" where width <= 64: return Self.truth(signed.0 < signed.1)
        case "bvsle" where width <= 64: return Self.truth(signed.0 <= signed.1)
        case "bvsgt" where width <= 64: return Self.truth(signed.0 > signed.1)
        case "bvsge" where width <= 64: return Self.truth(signed.0 >= signed.1)
        default: return nil
        }
    }

    /// The literal that `function`, an extension or an extraction, gives on `value`, of `width` bits, or nil where it
    /// is neither.
    private static func resized(_ value: UInt128, from width: Int, by function: String, giving sort: Sort) -> Term? {
        guard case .bitVector(let wider) = sort else { return nil }
        if function.hasPrefix("(_ zero_extend") || function.hasPrefix("(_ extract") {
            return .literal(value, width: wider)
        }
        if function.hasPrefix("(_ sign_extend") {
            let isNegative = width > 0 && value >> (width - 1) & 1 == 1
            return .literal(isNegative ? value | ~Self.mask(width) : value, width: wider)
        }
        return nil
    }

    /// `value`, of `width` bits, read in two's complement. Only a width an Int128 holds is read so.
    private static func signedValue(_ value: UInt128, width: Int) -> Int128 {
        guard width <= 64 else { return 0 }
        let isNegative = value >> (width - 1) & 1 == 1
        return isNegative ? Int128(value) - (Int128(1) << width) : Int128(value)
    }

    private static func truth(_ value: Bool) -> Term {
        value ? .true : .false
    }

    /// The bits below `width` set, and the rest clear.
    static func mask(_ width: Int) -> UInt128 {
        width >= 128 ? ~0 : (UInt128(1) << width) - 1
    }
}

extension Term {
    /// The literal of `width` bits that holds the low bits of `bits`.
    static func literal(_ bits: UInt128, width: Int) -> Term {
        Term(text: "(_ bv\(bits & SMTScript.mask(width)) \(width))", sort: .bitVector(width: width))
    }

    /// The bits the term holds, where it is a bit-vector literal.
    var literalBits: UInt128? {
        // A literal reads `(_ bvN W)`: its digits run from after `bv` to the space before its width.
        guard text.hasPrefix("(_ bv") else { return nil }
        let digits = text.dropFirst(5).prefix { $0 != " " }
        return UInt128(digits)
    }
}
