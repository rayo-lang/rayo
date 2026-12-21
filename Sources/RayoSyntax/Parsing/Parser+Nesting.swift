internal import RayoDiagnostics
internal import RayoSource

extension Parser {
    /// Checks the nesting limit before descending into a construct.
    mutating func parseNested<Part>(
        _ kind: borrowing NestingKind = .expression,
        _ parse: borrowing (inout Parser) throws(ParseFailure) -> Part,
    ) throws(ParseFailure) -> Part {
        guard nesting.enter(kind) else {
            throw failTooDeep(past: kind.maximumDepth, at: current.location)
        }
        defer { nesting.leave(kind) }

        return try parse(&self)
    }

    /// Parses a block one level below its enclosing construct.
    mutating func parseNestedBlock() throws(ParseFailure) -> Block {
        try parseNested { parser throws(ParseFailure) in try parser.parseBlock() }
    }

    /// Measures a subtree independently of any siblings already parsed.
    mutating func measuringDepth<Part>(
        _ parse: borrowing (inout Parser) throws(ParseFailure) -> Part,
    ) throws(ParseFailure) -> Part {
        let enclosing = nesting.beginMeasurement()
        defer { nesting.endMeasurement(enclosing: enclosing) }

        return try parse(&self)
    }

    /// Checks the full expression depth, including chains built without recursive calls.
    mutating func checkedDepth(_ expression: consuming Expr) throws(ParseFailure) -> Expr {
        guard nesting.record(levels: expression.levels) else {
            throw failTooDeep(past: NestingKind.expression.maximumDepth, at: expression.location)
        }
        return expression
    }

    /// Records where the nesting limit was exceeded.
    private mutating func failTooDeep(
        past limit: consuming Int,
        at location: consuming SourceLocation,
    ) -> ParseFailure {
        reportError(.nestingTooDeep(limit: limit), at: location)
        return ParseFailure()
    }
}
