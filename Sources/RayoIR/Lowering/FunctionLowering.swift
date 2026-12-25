import RayoCheckedModule
import RayoSource

/// Lowers one function's body, statements and expressions alike, into its control-flow graph, and makes the IR
/// body of it.
struct FunctionLowering: ~Copyable {
    /// The blocks that a `continue` and a `break` in a loop's body go to.
    struct Loop {
        /// Goes on to the next pass, where there is one.
        var next: BlockID
        var exit: BlockID
        /// The array that a `for` loop goes over, which stays borrowed until the loop ends. Nil for any other loop.
        var subject: HeldPlace?
    }

    /// A place that nothing may change or move for a while.
    struct HeldPlace {
        let place: Place
        /// Where the source writes what holds it.
        let range: SourceLocation
    }

    var builder: FunctionBuilder
    /// The loops around the code being lowered, innermost last.
    var loops: [Loop] = []
    /// A loop jump exits only the guards entered inside that loop.
    var guardSubjects: [(place: Place, range: SourceLocation, loopDepth: Int)] = []

    init(builder: consuming FunctionBuilder) {
        self.builder = builder
    }

    /// Makes the IR body of the statements lowered so far, which are the body of a function whose result type is
    /// `result`.
    consuming func body(returning result: borrowing RayoType) -> IRBody {
        // End the last block, which a run reaches only in a Void function: the checker makes others return first.
        builder.end(with: result == .void ? .return(nil) : .unreachable)
        return builder.body()
    }
}
