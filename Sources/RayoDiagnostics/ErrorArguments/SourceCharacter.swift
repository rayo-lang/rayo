/// A character of the source, as an error shows it: `'$'`, or `U+00A0` for one that can't be seen.
public struct SourceCharacter: Sendable, Hashable, ExpressibleByUnicodeScalarLiteral, CustomStringConvertible {
    private let scalar: Unicode.Scalar

    public init(_ scalar: consuming Unicode.Scalar) { self.scalar = scalar }

    public init(unicodeScalarLiteral scalar: Unicode.Scalar) { self.init(scalar) }

    public var description: String {
        // A character that can be seen stands for itself.
        guard !isVisible else {
            return "'\(scalar)'"
        }

        // A code point has at least four digits.
        let digits = String(scalar.value, radix: 16, uppercase: true)
        return "U+" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }

    /// Whether the character shows on its own. A space or a control character doesn't, nor one that only changes how
    /// the text beside it looks, nor one that Unicode gives no look.
    private var isVisible: Bool {
        // Unicode counts the blank Braille pattern and the musical null notehead among the symbols that show.
        if ["\u{2800}", "\u{1D159}"].contains(scalar) {
            return false
        }

        // The category tells for any other character.
        return switch scalar.properties.generalCategory {
        case .control,
            .format,
            .privateUse,
            .unassigned,
            .spaceSeparator,
            .lineSeparator,
            .paragraphSeparator,
            .nonspacingMark,
            .spacingMark,
            .enclosingMark:
            false

        // A few letters, such as the Hangul fillers, are blank too.
        default:
            !scalar.properties.isDefaultIgnorableCodePoint
        }
    }
}
