/// The declarations and definitions of an SMT-LIB script, built term by term. Each term built from others is defined
/// once under a name of its own, and building the same term again gives back that name.
struct SMTScript: Sendable {
    /// The commands, in the order the script runs them.
    private(set) var commands: [String] = []
    /// The name each expression is defined under, by its text.
    private var defined: [String: Term] = [:]
    /// How many names the script has given.
    private var named = 0

    /// A fresh constant of `sort`, which the solver may give any value.
    mutating func declare(_ sort: Sort) -> Term {
        let name = "v\(named)"
        named += 1
        commands.append("(declare-const \(name) \(sort.text))")
        return Term(text: name, sort: sort)
    }

    /// The term that applies `function`, such as `bvadd` or `(_ zero_extend 1)`, to `arguments`, of `sort`: a literal
    /// where the arguments are literals it folds.
    mutating func apply(_ function: String, _ arguments: [Term], giving sort: Sort) -> Term {
        if let folded = Self.folded(function, arguments, giving: sort) { return folded }
        let expression = "(\(function) \(arguments.map(\.text).joined(separator: " ")))"
        if let term = defined[expression] { return term }

        let name = "t\(named)"
        named += 1
        commands.append("(define-fun \(name) () \(sort.text) \(expression))")
        let term = Term(text: name, sort: sort)
        defined[expression] = term
        return term
    }
}
