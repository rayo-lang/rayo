import RayoCheckedModule

/// Where a `return`, a `break` and a `continue` in the code being checked leave for: the function's result, and the
/// loops around the code.
struct JumpTargets {
    /// The function's result type, as its declaration gives it.
    let result: DeclaredResult
    /// How many of the body's locals were declared before the pass of the innermost loop around the code began, or nil
    /// where no loop encloses the code. The locals declared since end with the pass.
    private(set) var localsBeforeLoop: Int?

    init(result: consuming DeclaredResult) {
        self.result = result
    }

    /// The targets of the code in the body of a loop that this code holds, before which the function's body declares
    /// `count` locals.
    func insideLoop(after count: consuming Int) -> JumpTargets {
        var inside = self
        inside.localsBeforeLoop = count
        return inside
    }
}
