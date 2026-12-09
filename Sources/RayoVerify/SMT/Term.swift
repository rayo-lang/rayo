/// A term of an SMT-LIB script, with its sort: a literal, or a name that the script declares or defines. A term the
/// script builds from others is defined once under a name, so a term is never more than a name or a literal, and a
/// value that many others use is written once.
struct Term: Hashable, Sendable {
    let text: String
    let sort: Sort

    static let `true` = Term(text: "true", sort: .bool)
    static let `false` = Term(text: "false", sort: .bool)

    /// The bit vector of `width` bits that holds `value` in two's complement, keeping its low bits where it is wider.
    static func bits(_ value: Int128, width: Int) -> Term {
        let modulus = Int128(1) << width
        let low = width < 127 ? ((value % modulus) + modulus) % modulus : value
        return Term(text: "(_ bv\(low) \(width))", sort: .bitVector(width: width))
    }
}
