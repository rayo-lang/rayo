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
        /// How many of the held subjects are still held in the block. The jump leaves the code that holds the rest.
        let heldCount: Int
    }

    /// The subject of a match or a loop, which the source writes at the range. A path that leaves the code holding it
    /// uses it once more.
    enum HeldSubject {
        /// A place that nothing may change or move until then.
        case place(Place, at: SourceLocation)
        /// What a loop has left in the array it owns, which it drops then.
        case remaining(RemainingElements, at: SourceLocation)

        /// The hidden local that holds the subject, or the address of the place it is.
        var local: LocalID {
            switch self {
            case .place(let place, _):
                place.root.holder
            case .remaining(let elements, _):
                elements.array
            }
        }
    }

    var builder: FunctionBuilder
    /// What each call may do through pointers.
    let pointers: PointerEffects
    /// The loops around the code being lowered, innermost last.
    var loops: [Loop] = []
    /// The subjects that the code being lowered holds, innermost last: that of each match whose guard it is in, and
    /// that of each loop over an array around it.
    var heldSubjects: [HeldSubject] = []

    /// Lowers into `builder`, where `pointers` says what each call may do through pointers.
    init(builder: consuming FunctionBuilder, calling pointers: consuming PointerEffects) {
        self.builder = builder
        self.pointers = pointers
    }

    /// Makes the IR body of the statements lowered so far, which are the body of a function whose result type is
    /// `result`.
    consuming func body(returning result: borrowing RayoType) -> IRBody {
        // End the last block, which a run reaches only in a Void function: the checker makes others return first.
        builder.end(with: result == .void ? .return(nil) : .unreachable)
        return builder.body()
    }
}
