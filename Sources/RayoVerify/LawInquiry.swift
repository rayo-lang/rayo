internal import RayoCheckedProgram
internal import RayoIR

/// The questions the verifier asks a solver about one law, and what it makes of the answers. It asks in two rounds:
/// first whether any input fails each of the law's checks, then, of each check some input fails, which input does, so
/// that the solver builds a model only where it has one to give.
struct LawInquiry {
    /// The law's checks, or why the verifier can't follow it.
    private let encoding: Result<LawEncoding, UnsupportedCode>
    /// Whether some input fails each check, in their order: `sat` where one does, `unsat` where none does, and
    /// `unknown` where the solver couldn't decide in its time. Nil until the solver answers.
    private var answers: [String]?
    /// For each check that some input fails, in their order, the value of each input of one that does, or nil where
    /// the solver, asked again, couldn't find one in its time. Nil until the solver answers.
    private var counterexamples: [[(name: String, value: String)]?]?

    init(law: FunctionID, of program: IRProgram, bound: Int) {
        encoding = Result { () throws(UnsupportedCode) in try LawEncoding(law: law, of: program, bound: bound) }

        // A law with no checks has nothing to ask.
        if case .success(let encoding) = encoding, encoding.checks.isEmpty {
            answers = []
            counterexamples = []
        }
    }

    /// The script the solver runs to answer the inquiry's next question, or nil where it has no more to ask.
    var nextScript: String? {
        guard case .success(let encoding) = encoding else { return nil }
        guard let answers else { return Self.script(of: encoding, asking: encoding.checks, forModels: false) }
        guard counterexamples == nil else { return nil }
        let failing = encoding.checks.indices.filter { answers[$0] == "sat" }.map { encoding.checks[$0] }
        return Self.script(of: encoding, asking: failing, forModels: true)
    }

    /// Takes in what the solver printed for `nextScript`.
    mutating func take(_ printed: String) throws(Verifier.SolverFailure) {
        guard case .success(let encoding) = encoding else { preconditionFailure("a law that can't be followed") }
        let expressions = try Self.parse(printed)
        guard let answers else {
            let answers = try Self.answers(in: expressions, count: encoding.checks.count)
            self.answers = answers

            // A law whose checks no input fails, or that has no inputs to give, has no models to ask for.
            let failing = answers.count { $0 == "sat" }
            if failing == 0 || encoding.inputs.isEmpty { counterexamples = Array(repeating: [], count: failing) }
            return
        }
        let failing = answers.count { $0 == "sat" }
        counterexamples = try Self.counterexamples(in: expressions, count: failing, of: encoding.inputs)
    }

    /// What the inquiry found of the law, once the solver has answered all it asked.
    var outcome: LawVerdict.Outcome {
        let encoding: LawEncoding
        switch self.encoding {
        case .success(let encoded): encoding = encoded
        case .failure(let code): return .unsupported(code)
        }
        guard let answers, let counterexamples else { preconditionFailure("an inquiry the solver hasn't answered") }

        var found: [LawVerdict.Finding] = []
        var failing = counterexamples.makeIterator()
        for (check, answer) in zip(encoding.checks, answers) where answer != "unsat" {
            let counterexample = answer == "sat" ? failing.next() ?? nil : nil
            found.append(LawVerdict.Finding(reason: check.reason, range: check.range, counterexample: counterexample))
        }
        if found.isEmpty { return .proved }
        return found.contains { $0.reason.isPanic && $0.counterexample != nil } ? .failed(found) : .unproved(found)
    }

    /// The script that asks whether any input fails each of `checks`, and, `forModels`, which input does.
    private static func script(of encoding: LawEncoding, asking checks: [Check], forModels: Bool) -> String {
        let header = ["(set-option :produce-models \(forModels))", "(set-logic QF_BV)"]
        let model = forModels ? "\n(get-value (\(encoding.inputs.map(\.term.text).joined(separator: " "))))" : ""
        let queries = checks.map { "(push 1)\n(assert \($0.condition.text))\n(check-sat)\(model)\n(pop 1)" }
        return (header + encoding.script.commands + queries).joined(separator: "\n") + "\n"
    }

    /// What the solver printed, as S-expressions. An error the solver reports is a fault in the script, but for the
    /// one a model asked of a check with none gives.
    private static func parse(_ printed: String) throws(Verifier.SolverFailure) -> [SExpression] {
        let expressions = SExpression.parse(printed)
        for case .list(let parts) in expressions where parts.first == .atom("error") {
            guard case .atom(let message)? = parts.last, !message.contains("model is not available") else { continue }
            throw Verifier.SolverFailure(message: "the solver reported \(message)")
        }
        return expressions
    }

    /// The solver's answers to `count` checks in `expressions`.
    private static func answers(
        in expressions: [SExpression], count: Int,
    ) throws(Verifier.SolverFailure) -> [String] {
        let answers = expressions.compactMap(answer)
        guard answers.count == count else {
            throw Verifier.SolverFailure(message: "the solver answered \(answers.count) of \(count) checks")
        }
        return answers
    }

    /// The input that fails each of `count` checks in `expressions`, where each check prints its answer, then its
    /// model where it has one, or an error where it has none.
    private static func counterexamples(
        in expressions: [SExpression], count: Int, of inputs: [LawEncoding.Input],
    ) throws(Verifier.SolverFailure) -> [[(name: String, value: String)]?] {
        var counterexamples: [[(name: String, value: String)]?] = []
        for (position, expression) in expressions.enumerated() {
            guard let answer = answer(expression) else { continue }
            let next = expressions.indices.contains(position + 1) ? expressions[position + 1] : nil
            guard answer == "sat", case .list(let model)? = next else {
                counterexamples.append(nil)
                continue
            }
            counterexamples.append(zip(inputs, model).map { ($0.name, value($1, of: $0.type)) })
        }
        guard counterexamples.count == count else {
            throw Verifier.SolverFailure(message: "the solver answered \(counterexamples.count) of \(count) checks")
        }
        return counterexamples
    }

    /// The answer `expression` gives to a `check-sat`, or nil where it gives none.
    private static func answer(_ expression: SExpression) -> String? {
        guard case .atom(let answer) = expression, ["sat", "unsat", "unknown"].contains(answer) else { return nil }
        return answer
    }

    /// The value the solver gives an input of `type` in a pair of a model, `(name value)`, as Rayo writes it.
    private static func value(_ pair: SExpression, of type: ScalarType) -> String {
        guard case .list(let parts) = pair, parts.count == 2, case .atom(let literal) = parts[1] else { return "?" }
        guard type.isInteger, let bits = UInt128(bitVector: literal) else { return literal }
        // A signed integer whose top bit is set is negative, in two's complement.
        let width = type.bitWidth
        if type.isSigned, bits >> (width - 1) == 1 { return String(Int128(bits) - (Int128(1) << width)) }
        return String(bits)
    }
}

private extension UInt128 {
    /// The value of an SMT-LIB bit-vector literal, `#x…` in hexadecimal or `#b…` in binary.
    init?(bitVector literal: String) {
        if literal.hasPrefix("#x") {
            self.init(literal.dropFirst(2), radix: 16)
        } else if literal.hasPrefix("#b") {
            self.init(literal.dropFirst(2), radix: 2)
        } else {
            return nil
        }
    }
}
