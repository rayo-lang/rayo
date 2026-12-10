internal import RayoDiagnostics
internal import RayoSource

/// Parses `static if`s, at a file's top level and in a function's body. Both branches are parsed, whichever the
/// target takes, so a syntax error in either is reported.
extension Parser {
    /// After the `static`: `'if' expression branch ('else' ('static' static-if | branch))?`, where `parseBranch`
    /// reads a branch. A condition that fails is reported, and skipped up to the `{` of the branch after it.
    mutating func parseStaticIf<Branch>(
        _ parseBranch: borrowing (inout Parser) throws(ParseFailure) -> Branch,
    ) throws(ParseFailure) -> StaticIf<Branch> {
        guard consume(.if) else { throw fail(ErrorCode.missingStaticIf) }
        let condition = parseStaticCondition()
        let then = try parseBranch(&self)
        let otherwise = consume(.else) ? try parseStaticElse(parseBranch) : nil
        return StaticIf(condition: consume condition, then: consume then, otherwise: consume otherwise)
    }

    /// After a `static if`'s `else`: a branch, or the `static if` of an `else static if`.
    private mutating func parseStaticElse<Branch>(
        _ parseBranch: borrowing (inout Parser) throws(ParseFailure) -> Branch,
    ) throws(ParseFailure) -> StaticElse<Branch> {
        if consume(.static) {
            // An `else static if` is a level deeper than the `static if` it follows, as an `else if` is.
            .staticIf(try parseNested { parser throws(ParseFailure) in try parser.parseStaticIf(parseBranch) })
        } else {
            // An `else` without a `static` after it takes a branch of its own.
            .branch(try parseBranch(&self))
        }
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
