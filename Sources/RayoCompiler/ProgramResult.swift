/// A program and whether an earlier error could explain a missing entry point.
struct ProgramResult<Program> {
    let program: Program
    let mainMayHaveFailed: Bool
}
