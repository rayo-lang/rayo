/// What a walk of a body's code calls for each statement and expression it comes to, each before those inside it.
protocol BodyVisitor: ~Copyable {
    mutating func visit(_ statement: borrowing CheckedStmt)
    mutating func visit(_ expression: borrowing CheckedExpr)
}

extension CheckedBody {
    /// Lends `visitor` each statement and expression of the body in turn. The names of a match's arms are left out,
    /// since each only takes a part of the subject.
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        for statement in statements {
            statement.walk(&visitor)
        }
    }
}

private extension CheckedStmt {
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        // Visit the statement itself.
        visitor.visit(self)

        // Walk what it holds, in the order it runs.
        switch self {
        case .expression(let value),
            .returnStmt(let value?),
            .binding(_, _, let value?):
            value.walk(&visitor)
        case .assign(let place, let value),
            .compoundAssign(let place, _, let value):
            place.walk(&visitor)
            value.walk(&visitor)
        case .whileStmt(let condition, _, let body):
            condition.walk(&visitor)
            body.forEach { $0.walk(&visitor) }
        case .forStmt(let loop):
            loop.walk(&visitor)
        case .scope(let statements),
            .staticIf(let statements, _):
            statements.forEach { $0.walk(&visitor) }
        case .returnStmt(nil),
            .binding(_, _, nil),
            .otherTargetExit,
            .breakStmt,
            .continueStmt:
            break
        }
    }
}

private extension CheckedForLoop {
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        // Walk what gives the loop its values.
        switch subject {
        case .range(let range):
            range.lower.walk(&visitor)
            range.upper.walk(&visitor)
        case .array(let array):
            array.value.walk(&visitor)
        }

        // Walk what each pass runs.
        condition?.walk(&visitor)
        body.forEach { $0.walk(&visitor) }
    }
}

private extension CheckedExpr {
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        // Visit the expression itself.
        visitor.visit(self)

        // Walk what it holds, in the order it runs.
        switch kind {
        case .integerLiteral, .floatLiteral, .boolLiteral:
            break
        case .place(let place, _),
            .copy(let place),
            .consume(let place),
            .arrayCount(let place, _, _),
            .discriminant(let place):
            place.walk(&visitor)
        case .unary(_, let operand),
            .filledArray(let operand):
            operand.walk(&visitor)
        case .binary(_, let left, let right),
            .shortCircuit(_, let left, let right):
            left.walk(&visitor)
            right.walk(&visitor)
        case .call(_, let arguments):
            arguments.forEach { $0.walk(&visitor) }
        case .if(let condition, let then, let otherwise):
            condition.walk(&visitor)
            then.walk(&visitor)
            otherwise.walk(&visitor)
        case .match(let match):
            match.walk(&visitor)
        case .block(let statements, let value):
            statements.forEach { $0.walk(&visitor) }
            value?.walk(&visitor)
        case .arrayLiteral(let elements):
            elements.forEach { $0.walk(&visitor) }
        }
    }
}

private extension CheckedMatch {
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        // Walk the subject.
        value.walk(&visitor)

        // Walk the guard and the body of each arm.
        for arm in arms {
            arm.test.condition?.walk(&visitor)
            arm.body.walk(&visitor)
        }
    }
}

private extension CheckedBranch {
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        statements.forEach { $0.walk(&visitor) }
        value?.walk(&visitor)
    }
}

private extension CheckedPlace {
    /// Walks what naming the place evaluates: the value its root lies in, and its elements' indices.
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        // Walk what the place starts from.
        switch root {
        case .temporary(let value),
            .pointee(let value, _):
            value.walk(&visitor)
        case .local:
            break
        }

        // Walk the index of each element on the way.
        for case .element(let index, _, _) in steps {
            index.walk(&visitor)
        }
    }
}

private extension CheckedArgument {
    func walk(_ visitor: inout some BodyVisitor & ~Copyable) {
        switch self {
        case .borrowed(let value),
            .owned(let value):
            value.walk(&visitor)
        case .mutable(let place):
            place.walk(&visitor)
        }
    }
}
