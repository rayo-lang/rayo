import RayoCheckedModule
import RayoSource

/// Lowers one function's body, statements and expressions alike, into its control-flow graph, and makes the IR
/// body of it.
struct FunctionLowering: ~Copyable {
    /// The blocks that a `continue` and a `break` in a loop's body go to.
    struct Loop {
        var header: BlockID
        var exit: BlockID
    }

    var builder: FunctionBuilder
    /// A match lends a mutable place once, including the computation of any index in it.
    var mutablePointers: [LocalID: LocalID] = [:]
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
        var body = builder.body()
        for (binding, pointer) in mutablePointers {
            body.mutableBindings[pointer] = binding
        }
        return body
    }
}
