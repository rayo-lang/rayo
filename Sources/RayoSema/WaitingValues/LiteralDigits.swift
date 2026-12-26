import RayoCheckedModule

/// A number literal's digits, shortened so that Swift reads a float from them however long the literal is.
struct LiteralDigits: ~Copyable {
    /// The most digits kept. No value halfway between two neighboring Doubles or Floats has more, so any digits after
    /// them change how the literal rounds only by whether one isn't 0.
    private static let greatestCount = 768

    /// Text that rounds to the same float as the literal's own digits do.
    private let text: String

    /// Shortens `written`, a literal's digits as its token holds them: decimal ones, which may have a `.` and an
    /// exponent, or hexadecimal ones after a `0x`.
    init(_ written: consuming String) {
        // Split the exponent off the digits. An `e` after a `0x` is a digit.
        let isHexadecimal = written.hasPrefix("0x")
        let parts = isHexadecimal
            ? [written.dropFirst(2)]
            : written.split(maxSplits: 1) { $0 == "e" || $0 == "E" }
        let writtenExponent = parts.count == 2 ? Self.exponent(parts[1]) : 0

        // Drop the zeros at both ends of the digits. Besides making the text too long to read, enough zeros after a
        // value halfway between two floats make Swift round it up.
        let (whole, fraction) = Self.splitAtPoint(parts[0].utf8)
        let digits = Array(whole) + Array(fraction)
        let isNotZero = { (digit: UInt8) in digit != UInt8(ascii: "0") }
        guard let first = digits.firstIndex(where: isNotZero), let last = digits.lastIndex(where: isNotZero) else {
            // Without any other digit, the value is 0 whatever the exponent.
            text = "0"
            return
        }

        // Keep the most digits that can matter, as a whole number. A 1 stands for any left out, the last of which
        // isn't 0.
        let kept = digits[first...last].prefix(Self.greatestCount)
        var number = String(decoding: kept, as: UTF8.self)
        var exponent = writtenExponent + whole.count - kept.endIndex
        if kept.endIndex <= last {
            number.append("1")
            exponent -= 1
        }

        // The exponent of a hexadecimal float counts bits, four for each digit.
        text = isHexadecimal ? "0x\(number)p\(exponent * 4)" : "\(number)e\(exponent)"
    }

    /// The digits of `number` in front of its `.` and those after it, or no digits after it where it has no `.`.
    private static func splitAtPoint(
        _ number: consuming Substring.UTF8View,
    ) -> (whole: Substring.UTF8View, fraction: Substring.UTF8View) {
        let point = number.firstIndex(of: UInt8(ascii: ".")) ?? number.endIndex
        return (number[..<point], number[point...].dropFirst())
    }

    /// The exponent that `text` writes, with its sign, held within half of an Int's range. An exponent at either limit
    /// outweighs the digits of any literal, and leaves room to add their count to it.
    private static func exponent(_ text: borrowing Substring) -> Int {
        let limits = Int.min / 2 ... Int.max / 2
        guard let written = Int(copy text) else {
            // Digits that an Int can't hold.
            return text.hasPrefix("-") ? limits.lowerBound : limits.upperBound
        }
        return min(max(written, limits.lowerBound), limits.upperBound)
    }

    /// The value rounded once to `type`, a floating-point type, which is infinity where it is too large for the type.
    func rounded(to type: borrowing ScalarType) -> Double {
        // Round straight to the type. A value that went through a Double on its way to a Float would round twice.
        let value = if type.bitWidth == 32 {
            Float(text).map { Double($0) }
        } else {
            Double(text)
        }

        // The text is well-formed and short, so Swift reads a value from it, however large or small.
        guard let value else {
            preconditionFailure("Swift reads no float from '\(text)'")
        }
        return value
    }
}
