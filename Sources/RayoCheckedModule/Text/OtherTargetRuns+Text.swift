extension OtherTargetRuns: CustomStringConvertible {
    /// The locals read, then what each other platform's run does, such as
    /// `reading %0; other: read %0.1 @3:5-3:8, return; other: same`.
    public var description: String {
        let locals = readLocals.map { " %\($0.index)" }.joined()
        let runs = steps.map { steps in
            "other: " + (steps.map { $0.isEmpty ? "nothing" : Self.text(of: $0) } ?? "same")
        }
        return (["reading" + (locals.isEmpty ? " nothing" : locals)] + runs).joined(separator: "; ")
    }

    private static func text(of steps: borrowing [RunStep<LocalPlace>]) -> String {
        steps.map { text(of: $0) }.joined(separator: ", ")
    }

    /// What `step` does, such as `assign %0.1[2] @3:5-3:8`, `choose {return} or {}` or `loop {} do {break}`.
    private static func text(of step: borrowing RunStep<LocalPlace>) -> String {
        switch step {
        case .read(let part, let range):
            "read \(part) \(range.dumpText)"
        case .assign(let part, let range):
            "assign \(part) \(range.dumpText)"
        case .choice(let ways):
            "choose " + ways.map { "{\(text(of: $0))}" }.joined(separator: " or ")
        case .loop(let test, let alwaysHolds, let body):
            "loop {\(text(of: test))} \(alwaysHolds ? "always " : "")do {\(text(of: body))}"
        case .jump(let jump):
            "\(jump)"
        }
    }
}
