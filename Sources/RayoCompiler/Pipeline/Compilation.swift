import RayoDiagnostics

/// The result of one stage and the diagnostics collected so far. Each step hands both to the next.
struct Compilation<Value>: ~Copyable {
    private let value: Value?
    private(set) var diagnostics: [Diagnostic]

    init(value: consuming Value?, diagnostics: consuming [Diagnostic]) {
        self.value = consume value
        self.diagnostics = consume diagnostics
    }

    /// A missing result skips later stages. Recoverable errors still leave a result for them to check.
    consuming func then<Next>(
        _ step: borrowing (consuming Value, inout [Diagnostic]) -> Next?,
    ) -> Compilation<Next> {
        let next = value.flatMap { step($0, &diagnostics) }
        return Compilation<Next>(value: consume next, diagnostics: diagnostics)
    }

    /// Run the step and collect its diagnostics while keeping the current value.
    consuming func complete<Next>(
        after step: borrowing (borrowing Value, inout [Diagnostic]) -> Next,
    ) -> Self {
        if let value {
            _ = step(value, &diagnostics)
        }
        return consume self
    }

    /// Append diagnostics and return the value. Throw if the value is missing or any reported diagnostic is an error.
    consuming func value(reporting errors: inout [Diagnostic]) throws(CompilationError) -> Value {
        errors += diagnostics
        guard let value, !errors.contains(where: { $0.severity == .error }) else {
            throw .rejected(errors.inSourceOrder)
        }
        return consume value
    }
}
