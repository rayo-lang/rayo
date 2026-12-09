internal import RayoCheckedProgram
public import RayoIR

/// Proves a program's laws: for each, it asks a solver whether any input makes a run of it fail one of its checks,
/// and, for each check some input fails, which input does.
public enum Verifier {
    /// Why the verifier couldn't ask the solver.
    public struct SolverFailure: Error, Sendable {
        public var message: String
    }

    /// The verdict on each law of `program`, in the order it declares them, within `limits`. `solve` runs SMT-LIB
    /// scripts: it's given scripts it may run at once, and the seconds the solver may take over each `check-sat` in
    /// them, or nil where it may take as long as each needs, and gives what the solver prints for each, or nil for one
    /// it can't run.
    public static func verify(
        _ program: IRProgram, within limits: VerificationLimits, solve: ([String], Int?) -> [String?],
    ) throws(SolverFailure) -> [LawVerdict] {
        var inquiries = program.laws.map { LawInquiry(law: $0, of: program, bound: limits.unwind) }

        // The solver is asked in rounds, each holding the next question of every law that has one, so that it may
        // answer a round's questions at once.
        while true {
            let asking = inquiries.indices.compactMap { index in inquiries[index].nextScript.map { (index, $0) } }
            guard !asking.isEmpty else { break }

            let printed = solve(asking.map(\.1), limits.timePerCheck.seconds)
            guard printed.count == asking.count else {
                throw SolverFailure(message: "the solver ran \(printed.count) of \(asking.count) scripts")
            }
            for ((index, _), printed) in zip(asking, printed) {
                guard let printed else { throw SolverFailure(message: "can't run the solver") }
                try inquiries[index].take(printed)
            }
        }

        return zip(program.laws, inquiries).map { LawVerdict(law: $0, outcome: $1.outcome) }
    }
}
