import RayoSource

/// A compiler error or warning, with source locations when it refers to the input.
public struct Diagnostic: Sendable, Hashable, CustomStringConvertible {
    /// A place a diagnostic points to beside its own, and the label that says what happened there.
    public struct LabeledRange: Sendable, Hashable {
        public let label: ErrorCode.Label
        public let range: SourceLocation

        public init(_ label: ErrorCode.Label, at range: SourceLocation) {
            self.label = label
            self.range = range
        }
    }

    public let code: ErrorCode
    public let severity: Severity
    /// Compiler failures that affect the whole build have no source location.
    public let range: SourceLocation?
    /// The other places that explain the diagnostic, in the order a reader goes through them.
    public let labeledRanges: [LabeledRange]

    /// Supply a range when the diagnostic refers to a specific part of the source.
    public init(_ code: ErrorCode, at range: SourceLocation? = nil, labeling labeledRanges: [LabeledRange] = []) {
        self.init(code, severity: code.severity, at: range, labeling: labeledRanges)
    }

    /// Override the default severity while retaining the code's message and labels.
    init(
        _ code: ErrorCode,
        severity: Severity,
        at range: SourceLocation?,
        labeling labeledRanges: [LabeledRange] = [],
    ) {
        let labels = code.labels
        precondition(labeledRanges.allSatisfy { labels[$0.label] != nil }, "\(code) declares no such label")
        self.code = code
        self.severity = severity
        self.range = range
        self.labeledRanges = labeledRanges
    }

    public var description: String {
        let origin = range?.start.description ?? "rayoc"
        return "\(origin): \(severity)[\(code.identifier)]: \(code.message)"
    }

    /// Each labeled place, as its position and its label's text, in order.
    public var notes: [String] {
        labeledRanges.map(note(of:))
    }

    /// Prefix source locations with their paths and leave compiler failures unqualified.
    public func lines(in paths: SourcePaths) -> [String] {
        // Each note carries its own location, independent of the main message.
        let message = range.map { "\(paths[$0.file]):\(description)" } ?? description
        let notes = labeledRanges.map { "\(paths[$0.range.file]):\(note(of: $0))" }
        return [message] + notes
    }

    /// The note of `labeled`, as its position and its label's text.
    private func note(of labeled: LabeledRange) -> String {
        // The initializer checked that the code declares each label.
        "\(labeled.range.start): note: \(code.labels[labeled.label]!)"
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
