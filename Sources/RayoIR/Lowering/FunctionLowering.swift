import RayoCheckedModule
import RayoSource

/// Lowers one function's body, statements and expressions alike, into its control-flow graph, and makes the IR
/// body of it.
struct FunctionLowering: ~Copyable {
    /// Where a `continue` and a `break` in a loop's body go.
    struct Loop {
        /// Goes on to the next pass, where there is one.
        let next: JumpTarget
        let exit: JumpTarget
    }

    /// A block that a jump goes to.
    struct JumpTarget {
        let block: BlockID
        /// How many of the held places are still held in the block. The jump leaves the code that holds the rest.
        let heldCount: Int
    }

    /// A place that nothing may change or move while the code that holds it runs.
    struct HeldPlace {
        let place: Place
        /// Where the source writes what holds it.
        let range: SourceLocation
    }

    var builder: FunctionBuilder
    /// The loops around the code being lowered, innermost last.
    var loops: [Loop] = []
    /// The subjects that the code being lowered holds, innermost last: that of each match whose guard it is in, and
    /// that of each loop over an array around it.
    var heldPlaces: [HeldPlace] = []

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
