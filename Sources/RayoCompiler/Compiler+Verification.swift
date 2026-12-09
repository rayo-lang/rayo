import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoSource
import RayoVerify

/// `rayoc --verify`: proving a file's laws, and reporting each law's verdict.
extension Compiler {
    /// What `rayoc` gives when it verifies the laws of the source file at `path`, within `limits`, with `solve`
    /// running the solver. It fails where the file has errors, or where any law isn't proved.
    static func verification(
        of path: String, within limits: VerificationLimits, readFile: (String) -> [UInt8]?,
        solve: ([String], Int?) -> [String?],
    ) -> CompilerResult {
        var proved = true
        var verified = result(compiling: path) { errors throws(CompilationError) in
            let verdicts = try verdicts(of: path, within: limits, readFile: readFile, solve: solve, errors: &errors)
            proved = verdicts.allSatisfy { if case .proved = $0.verdict.outcome { true } else { false } }
            return verdicts.map(\.text).joined()
        }
        if verified.exitCode == 0, !proved { verified.exitCode = 1 }
        return verified
    }

    /// The verdict on each law of the source file at `path`, once it checks, with its report.
    private static func verdicts(
        of path: String, within limits: VerificationLimits, readFile: (String) -> [UInt8]?,
        solve: ([String], Int?) -> [String?], errors: inout [Diagnostic],
    ) throws(CompilationError) -> [(verdict: LawVerdict, text: String)] {
        let front = try frontEnd(path, readFile: readFile, keepingLaws: true, errors: &errors)
        let program = try accepted(front, errors: errors).program
        let verdicts: [LawVerdict]
        do {
            verdicts = try Verifier.verify(program, within: limits, solve: solve)
        } catch {
            throw .failed(error.message)
        }
        let paths = sourcePaths(compiling: path)
        return verdicts.map { ($0, report(of: $0, in: program, paths: paths)) }
    }

    /// The lines that report `verdict`, on a law of `program`: the law and what was found of it, then a line for
    /// each check a run of it can fail, at its place in its file.
    private static func report(of verdict: LawVerdict, in program: IRProgram, paths: SourcePaths) -> String {
        let law = "law \(program.functions[verdict.law].name)"
        switch verdict.outcome {
        case .proved:
            return "\(law): proved\n"
        case .failed(let findings):
            return "\(law): failed\n" + findings.map { line(for: $0, paths: paths) }.joined()
        case .unproved(let findings):
            return "\(law): not proved\n" + findings.map { line(for: $0, paths: paths) }.joined()
        case .unsupported(let code):
            let place = "\(paths[code.range.file]):\(code.range.start)"
            return "\(law): can't be verified\n  \(place): it \(code.description)\n"
        }
    }

    /// The line that reports `finding`: where it is, what fails, and the inputs a run fails it on, or that the
    /// solver couldn't decide.
    private static func line(for finding: LawVerdict.Finding, paths: SourcePaths) -> String {
        let place = "  \(paths[finding.range.file]):\(finding.range.start): \(finding.reason.message)"
        guard let counterexample = finding.counterexample else { return "\(place), which the solver couldn't decide\n" }
        guard !counterexample.isEmpty else { return "\(place)\n" }
        let inputs = counterexample.map { "\($0.name) = \($0.value)" }.joined(separator: ", ")
        return "\(place), when \(inputs)\n"
    }
}
