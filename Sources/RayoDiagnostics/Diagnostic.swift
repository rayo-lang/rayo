import RayoSource

/// A compiler error or warning, with source locations when it refers to the input.
public struct Diagnostic: Sendable, Hashable, CustomStringConvertible {
    /// A place that explains a diagnostic beside its own, and what happened there.
    public struct Note: Sendable, Hashable, CustomStringConvertible {
        /// What happened at a note's place.
        public enum Kind: String, Sendable, Hashable {
            case move = "moved here"
            case borrow = "borrowed here"
            case mutableBorrow = "mutably borrowed here"
            case firstDeclaration = "first declared here"
        }

        public let kind: Kind
        public let range: SourceLocation

        public init(_ kind: consuming Kind, at range: consuming SourceLocation) {
            self.kind = kind
            self.range = range
        }

        public var description: String {
            "\(range.start): note: \(kind.rawValue)"
        }
    }

    public let code: ErrorCode
    public let severity: Severity
    /// Compiler failures that affect the whole build have no source location.
    public let range: SourceLocation?
    /// The other places that explain the diagnostic, in the order a reader goes through them.
    public let notes: [Note]

    /// Supply a range when the diagnostic refers to a specific part of the source.
    public init(
        _ code: consuming ErrorCode,
        at range: consuming SourceLocation? = nil,
        notes: consuming [Note] = [],
    ) {
        let severity = code.severity
        self.init(consume code, severity: severity, at: consume range, notes: consume notes)
    }

    /// Override the default severity while retaining the code's message.
    init(
        _ code: consuming ErrorCode,
        severity: consuming Severity,
        at range: consuming SourceLocation?,
        notes: consuming [Note] = [],
    ) {
        self.code = code
        self.severity = severity
        self.range = range
        self.notes = notes
    }

    public var description: String {
        let origin = range?.start.description ?? "rayoc"
        return "\(origin): \(severity)[\(code.identifier)]: \(code.message)"
    }

    /// Prefix source locations with their paths and leave compiler failures unqualified.
    public func lines(in paths: SourcePaths) -> [String] {
        // Each note carries its own location, independent of the main message.
        let message = range.map { "\(paths[$0.file]):\(description)" } ?? description
        return [message] + notes.map { "\(paths[$0.range.file]):\($0)" }
    }
}

extension Array where Element == Diagnostic {
    /// Sort by file and position, keeping compiler failures last and ties in reporting order.
    public var inSourceOrder: [Diagnostic] {
        enumerated().sorted { a, b in
            switch (a.element.range, b.element.range) {
            case (let lhs?, let rhs?):
                (lhs.file, lhs.start, a.offset) < (rhs.file, rhs.start, b.offset)
            case (_?, nil):
                true
            case (nil, _?):
                false
            case (nil, nil):
                a.offset < b.offset
            }
        }.map(\.element)
    }
}
