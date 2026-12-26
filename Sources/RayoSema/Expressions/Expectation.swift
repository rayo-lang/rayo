import RayoCheckedModule
import RayoDiagnostics

/// What a position expects of the value that stands in it: its type, the error a value of another type reports
/// there, and the position itself, which decides what happens to a place given to it.
struct Expectation {
    let type: RayoType
    /// The position's own error at a value of another type, or nil where the position reports the checker's: the
    /// conversion to write between two number types, and a plain mismatch otherwise.
    let mismatch: Mismatch?
    let position: Position

    init(_ type: RayoType, at position: Position, mismatch: Mismatch? = nil) {
        self.type = type
        self.position = position
        self.mismatch = mismatch
    }

    /// The error that a position reports in its own words, and the values it reports it at.
    enum Mismatch {
        /// Makes the error at a value of the type `found`, where the position expects `expected`.
        typealias Report = (_ expected: TypeName, _ found: TypeName) -> ErrorCode

        /// The error stands at a value of any other type.
        case always(Report)
        /// The error stands at any value but a number where another number type is expected, which reports the
        /// conversion to write.
        case unlessConvertible(Report)
    }
}
