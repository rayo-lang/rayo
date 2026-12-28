/// The way from a value to a part inside it, as an error names it: `'hand.ticket'`, `an element of 'slots'`, or
/// `'fare' in the payload of '.paid'`.
public struct PartPath: Sendable, Hashable, CustomStringConvertible {
    /// A step from a value to one that it holds.
    public enum Step: Sendable, Hashable {
        /// To a struct's field, or from an enum's payload to the value of it that has this label. A path joins the
        /// names that follow one another, as in `hand.ticket`.
        case named(String)
        /// To the payload of the case of this name.
        case payload(ofCase: String)
        /// To any element of an array.
        case element
    }

    /// The steps, the outermost first.
    private var steps: [Step] = []

    /// The path from a value to itself, which goes nowhere.
    public init() {}

    /// Whether the path leads to the value itself.
    public var isEmpty: Bool { steps.isEmpty }

    /// Goes on from the part the path leads to so far, by `step`.
    public mutating func append(_ step: consuming Step) {
        // A name inside a named part is written after it.
        if case .named(let name) = step, case .named(let holder)? = steps.last {
            steps[steps.count - 1] = .named("\(holder).\(name)")
        } else {
            steps.append(step)
        }
    }

    /// The innermost part first, then each part that holds it.
    public var description: String {
        steps.reduce("") { holder, step in
            switch step {
            case .named(let name):
                "'\(name)'" + (holder.isEmpty ? "" : " in \(holder)")
            case .payload(let name):
                "the payload of '.\(name)'" + (holder.isEmpty ? "" : " in \(holder)")
            case .element:
                "an element" + (holder.isEmpty ? "" : " of \(holder)")
            }
        }
    }
}
