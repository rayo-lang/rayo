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
        /// How many of the open scopes are still open in the block. The jump leaves the rest.
        let scopeCount: Int
    }

    var builder: FunctionBuilder
    /// What each call may do through pointers.
    let pointers: PointerEffects
    /// The program's types, which say what a value has to destroy.
    let types: TypeTable
    /// The loops around the code being lowered, innermost last.
    var loops: [Loop] = []
    /// The scopes around the code being lowered, innermost last.
    var scopes: [Scope] = []
    /// The index in `scopes` of the scope that declares each reference so far.
    var referenceScopes: [LocalID: Int] = [:]
    /// The parts that the blocks around the code being lowered hand on through each reference, the innermost last.
    var handedOnParts: [LocalID: [HandedOnPart]] = [:]

    /// Lowers into `builder`, where `pointers` says what each call may do through pointers, and `types` holds the
    /// program's types.
    init(
        builder: consuming FunctionBuilder,
        calling pointers: consuming PointerEffects,
        types: consuming TypeTable,
    ) {
        self.builder = builder
        self.pointers = pointers
        self.types = types
    }

    /// Makes the IR body of `statements`, the whole body of a function whose result type is `result`.
    consuming func body(
        of statements: consuming [CheckedStmt],
        returning result: borrowing RayoType,
    ) -> IRBody {
        // Lower the statements in a scope inside that of the parameters, which end after the body's own locals.
        openScope(.block)
        ownParameters()
        openScope(.block)
        lower(statements)

        // End the last block, which a run reaches only in a Void function: the checker makes others return first.
        closeScope()
        closeScope()
        builder.end(with: result == .void ? .return(nil) : .unreachable)
        return builder.body()
    }
}
