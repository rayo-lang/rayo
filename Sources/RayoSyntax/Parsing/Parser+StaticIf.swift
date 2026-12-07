internal import RayoDiagnostics
internal import RayoSource

/// Parses `static if`s, at a file's top level and in a function's body. Both branches are parsed, whichever the
/// target takes, so a syntax error in either is reported.
extension Parser {
    /// After the `static`: `'if' expression branch ('else' ('static' static-if | branch))?`, where `parseBranch`
    /// reads a branch, and `nest` makes the `else` branch that holds a nested `static if`, which began at `start`. A
    /// condition that fails is reported, and skipped up to the `{` of the branch after it.
    mutating func parseStaticIf<Branch>(
        _ parseBranch: (inout Parser) throws(ParseFailure) -> Branch,
        nesting nest: (inout Parser, _ nested: StaticIf<Branch>, _ start: SourceRange) -> Branch,
    ) throws(ParseFailure) -> StaticIf<Branch> {
        guard consume(.if) else { throw fail(ErrorCode.missingStaticIf) }
        let condition = parseStaticCondition()
        let then = try parseBranch(&self)
        guard consume(.else) else { return StaticIf(condition: condition, then: then, otherwise: nil) }

        // An `else` without a `static` after it takes a branch of its own.
        guard current.isKeyword(.static) else {
            return StaticIf(condition: condition, then: then, otherwise: try parseBranch(&self))
        }

        // An `else static if` is a level deeper than the `static if` it follows, as an `else if` is.
        let start = advance().range
        let nested = try parseNested { parser throws(ParseFailure) in
            try parser.parseStaticIf(parseBranch, nesting: nest)
        }
        return StaticIf(condition: condition, then: then, otherwise: nest(&self, nested, start))
    }

    /// The condition of a `static if`, or nil where it fails, which is reported and skipped up to the next `{`.
    private mutating func parseStaticCondition() -> Expr? {
        do throws(ParseFailure) {
            return try parseExpression()
        } catch {
            recover(upTo: [.lbrace])
            return nil
        }
    }
}
