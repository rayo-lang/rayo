import RayoSource

/// A step that a run may take through code, which names each place it uses as a `Place`. Only the steps that decide
/// which values a run reads are kept.
public enum RunStep<Place: Equatable & Sendable>: Equatable, Sendable {
    /// Reads the value at the place, which the source names at the location.
    case read(Place, at: SourceLocation)
    /// Gives the place a new value, which destroys the old one.
    case assign(Place, at: SourceLocation)

    /// Goes on by one of the ways, each some steps. No run goes on where there is none.
    case choice([[RunStep]])
    /// Takes `test` and then `body` over and over. A run may leave after any `test`, unless the loop's condition
    /// `alwaysHolds`. A jump in `test` is of the loop around this one.
    case loop(test: [RunStep], alwaysHolds: Bool, body: [RunStep])
    /// Goes where a jump of the kind does from here, so no run takes the steps after it.
    case jump(RunJump)

    /// Lends `visit` each step in `steps` that uses a place, those inside other steps included, in source order.
    public static func forEachUse(in steps: borrowing [RunStep], _ visit: (borrowing RunStep) -> Void) {
        for step in copy steps {
            switch step {
            case .read,
                .assign:
                visit(step)
            case .choice(let ways):
                for way in ways {
                    forEachUse(in: way, visit)
                }
            case .loop(let test, _, let body):
                forEachUse(in: test, visit)
                forEachUse(in: body, visit)
            case .jump:
                break
            }
        }
    }
}

/// A statement that ends a run's way through the code after it.
public enum RunJump: Equatable, Sendable {
    case `return`
    case `break`
    case `continue`
}
