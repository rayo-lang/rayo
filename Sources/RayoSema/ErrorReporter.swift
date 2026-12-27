import RayoDiagnostics
import RayoSource

/// What a check reports its errors to: the list of a whole check, or the errors of the one body it checks.
protocol ErrorReporter {
    /// Reports `code` at `range`. An error leaves the code there without a meaning.
    func report(_ code: consuming ErrorCode, at range: consuming SourceLocation)
}

extension ErrorReporter {
    /// Whether `name`, which a declaration writes at `range`, names what it declares, reporting it when it is `_`,
    /// which names nothing.
    func isNaming(_ name: borrowing String, at range: borrowing SourceLocation) -> Bool {
        // Any name but `_` names what it declares.
        guard name == "_" else {
            return true
        }

        // Report `_`.
        report(.underscoreDeclared, at: copy range)
        return false
    }
}
