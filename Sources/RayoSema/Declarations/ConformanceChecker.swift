import RayoDiagnostics
import RayoSource
import RayoSyntax

/// What a type's list of protocols says of copies of its values.
struct ListedCopyability {
    /// Whether the type lists `~Copyable`, so its values are never copied.
    var optsOut = false
    /// Where the type lists `Copyable`, which has the compiler confirm that it is copyable, or nil where it doesn't.
    var confirmation: SourceLocation?
}

/// Checks the protocols that types list after their headers' `:`, of which only `Copyable` is supported.
struct ConformanceChecker {
    /// The one protocol that a type may list, or opt out of.
    private static let copyable = "Copyable"

    let errors: ErrorList
    let resolver: TypeResolver<TypeNames>

    /// What `listed` says, reporting each entry that isn't `Copyable` or `~Copyable`, that is listed before it, or that
    /// contradicts one before it. A contradictory list says nothing.
    func check(_ listed: borrowing [Conformance]) -> ListedCopyability {
        var confirmation: SourceLocation?
        var optOut: SourceLocation?
        for conformance in copy listed {
            // Only the prelude's protocol means anything here.
            if let error = error(naming: conformance.type) {
                errors.report(error, at: conformance.location)
                continue
            }

            // Each form of it goes in the list once.
            let isRepeated = (conformance.isOptOut ? optOut : confirmation) != nil
            guard !isRepeated else {
                let name = (conformance.isOptOut ? "~" : "") + Self.copyable
                errors.report(.protocolListedTwice(name: name), at: conformance.location)
                continue
            }

            // Keep where the list has it.
            if conformance.isOptOut {
                optOut = conformance.location
            } else {
                confirmation = conformance.location
            }
        }

        // The later of two that contradict each other is reported.
        if let confirmation, let optOut {
            let later = confirmation.start < optOut.start ? optOut : confirmation
            errors.report(.copyableAndMoveOnly, at: later)
            return ListedCopyability()
        }
        return ListedCopyability(optsOut: optOut != nil, confirmation: confirmation)
    }

    /// The error for an entry that names `type`, or nil where it names the prelude's `Copyable`. A declaration of the
    /// module that has its name shadows it.
    private func error(naming type: borrowing TypeExpr) -> ErrorCode? {
        guard case .named(Self.copyable, _) = copy type else {
            return .unsupportedConformance
        }
        return resolver.kind(of: Self.copyable) == nil ? nil : .hiddenCopyable
    }
}
