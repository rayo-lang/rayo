import RayoSource

/// Prints the program after name resolution and type checking, before lowering to IR.
///
/// Struct and enum declarations come first, followed by the entry point and the functions it reaches.
/// Each function lists its locals before its statements, a hidden one without a name. Indentation shows how expressions
/// nest. Each expression ends with its type and source range, which names the file by its index where it isn't the
/// first.
///
/// ```
/// func "main.main()"() -> Void {
///   let %0 x: Int
///   bind %0 @2:9-2:10
///     binary add: Int @2:13-2:18
///       integer 1: Int @2:13-2:14
///       integer 2: Int @2:17-2:18
/// }
/// ```
public struct CheckedPrinter: ~Copyable {
    private let program: CheckedModule
    private var lines: [String] = []

    private init(_ program: consuming CheckedModule) {
        self.program = program
    }

    /// Returns the text printed by `rayoc --emit=checked`.
    public static func text(of program: consuming CheckedModule) -> String {
        // Write each line of the program.
        var printer = CheckedPrinter(program)
        printer.writeProgram()

        // Join them, each with a newline at its end.
        return printer.lines.map { $0 + "\n" }.joined()
    }

    private mutating func writeProgram() {
        // Write the structs and enums, the entry point, and then each function.
        for type in program.types.declared {
            lines += type.declarationLines
            lines.append("")
        }
        if let main = program.product.main {
            lines += ["main \(quoted(program.functions[main].qualifiedName))", ""]
        }
        for id in program.functions.ids(listingFirst: program.name) {
            writeFunction(id)
        }

        // Leave no blank line after the last item.
        if lines.last == "" {
            lines.removeLast()
        }
    }

    /// Writes a function's declaration, then its locals and its statements where it has a body.
    private mutating func writeFunction(_ id: consuming FunctionID) {
        // Write the declaration, which is all there is of a function without a body.
        let function = program.functions[id]
        let parameters = function.parameters.map(\.description).joined(separator: ", ")
        let header = "\(function.kind.keyword) \(quoted(function.qualifiedName))(\(parameters)) -> \(function.result)"
        guard let body = program.bodies[id] else {
            lines += [header, ""]
            return
        }

        // Write the locals and the statements between braces.
        lines.append(header + " {")
        for (index, local) in body.locals.enumerated() {
            let name = local.name.map { " \($0)" } ?? ""
            let declared = "\(local.kind.keyword) %\(index)\(name): \(local.kind.spelling(of: local.type))"
            lines.append("  \(declared) \(local.range.dumpText)")
        }
        write(body.statements, depth: 1)
        lines += ["}", ""]
    }

    private mutating func write(_ statements: consuming [CheckedStmt], depth: borrowing Int) {
        for statement in statements {
            write(statement, depth: depth)
        }
    }

    /// Writes a line that names what `statement` does, and the expressions and places it holds under it.
    private mutating func write(_ statement: consuming CheckedStmt, depth: borrowing Int) {
        switch statement {
        case .expression(let value):
            line("expression", depth)
            write(value, depth: depth + 1)
        case .binding(let local, let range, let value):
            line("bind %\(local.index) \(range.dumpText)", depth)
            if let value {
                write(value, depth: depth + 1)
            }
        case .assign(let place, let value):
            line("assign", depth)
            write(place, depth: depth + 1)
            write(value, depth: depth + 1)
        case .compoundAssign(let place, let op, let value):
            line("compound-assign \(op)", depth)
            write(place, depth: depth + 1)
            write(value, depth: depth + 1)
        case .whileStmt(let condition, let alwaysHolds, let body):
            line(alwaysHolds ? "while always-holds" : "while", depth)
            write(condition, depth: depth + 1)
            line("do", depth)
            write(body, depth: depth + 1)
        case .forStmt(let loop):
            write(loop, depth: depth)
        case .scope(let statements):
            line("scope", depth)
            write(statements, depth: depth + 1)
        case .otherTargetReads(let locals):
            line((["other-target-reads"] + locals.map { "%\($0.index)" }).joined(separator: " "), depth)
        case .otherTargetExit(let exit):
            line(text(of: exit), depth)
        case .breakStmt:
            line("break", depth)
        case .continueStmt:
            line("continue", depth)
        case .returnStmt(let value):
            line("return", depth)
            if let value {
                write(value, depth: depth + 1)
            }
        }
    }

    /// `exit` as what it leaves, then the parts it overwrites and the locals it hands on, such as `other-target-exit
    /// pass overwriting %0.1 handing-on %0 %2`, each only where there are any.
    private func text(of exit: borrowing OtherTargetExit) -> String {
        // Write what each list holds.
        let overwritten = exit.overwritten.map { part in
            "%\(part.local.index)" + part.fields.map { ".\($0)" }.joined()
        }
        let handedOn = exit.handedOn.map { "%\($0.index)" }

        // Name each after the scope it leaves.
        return [
            ["other-target-exit \(exit.scope)"],
            overwritten.isEmpty ? [] : ["overwriting"] + overwritten,
            handedOn.isEmpty ? [] : ["handing-on"] + handedOn,
        ]
        .joined()
        .joined(separator: " ")
    }

    /// Writes a line that names the local that `loop` declares, then its subject, its condition and its body.
    private mutating func write(_ loop: borrowing CheckedForLoop, depth: borrowing Int) {
        // Write the name.
        line(loop.name.map { "for %\($0.local.index) \($0.range.dumpText)" } ?? "for _", depth)

        // Write the subject.
        switch loop.subject {
        case .range(let range):
            let kind = range.includesUpper ? "closed" : "half-open"
            line("in \(kind) range: \(range.type) \(range.range.dumpText)", depth)
            write(range.lower, depth: depth + 1)
            write(range.upper, depth: depth + 1)
        case .array(let array):
            let use = participle(of: array.elementUse.placeUse)
            let held = "%\(array.local.index), each element \(use): \(array.value.type)"
            line("in array \(held) \(array.value.range.dumpText)", depth)
            write(array.value, depth: depth + 1)
        }

        // Write what each pass runs.
        if let condition = loop.condition {
            line("where", depth)
            write(condition, depth: depth + 1)
        }
        line("do", depth)
        write(loop.body, depth: depth + 1)
    }

    /// Writes a line that names what `expression` does, with its type and range, and the expressions and places it
    /// holds under it.
    private mutating func write(_ expression: consuming CheckedExpr, depth: borrowing Int) {
        // Name what the expression does, on a line of its own.
        line("\(head(of: expression.kind)): \(expression.type) \(expression.range.dumpText)", depth)

        // Write what it holds under that line.
        switch expression.kind {
        case .integerLiteral, .floatLiteral, .boolLiteral:
            break
        case .place(let place, _),
            .copy(let place),
            .consume(let place),
            .arrayCount(let place, _, _),
            .discriminant(let place):
            write(place, depth: depth + 1)
        case .unary(_, let operand),
            .filledArray(let operand):
            write(operand, depth: depth + 1)
        case .binary(_, let left, let right),
            .shortCircuit(_, let left, let right):
            write(left, depth: depth + 1)
            write(right, depth: depth + 1)
        case .call(_, let arguments):
            for argument in arguments {
                write(argument, depth: depth + 1)
            }
        case .arrayLiteral(let elements):
            for element in elements {
                write(element, depth: depth + 1)
            }
        case .if(let condition, let then, let otherwise):
            write(condition, depth: depth + 1)
            line("then", depth)
            write(then, depth: depth + 1)
            line("else", depth)
            write(otherwise, depth: depth + 1)
        case .match(let match):
            write(match, depth: depth)
        case .block(let statements, let value):
            write(CheckedBranch(statements: statements, value: value), depth: depth + 1)
        }
    }

    /// Writes the parts of `match` under its line: the local that holds its subject and what gives it its value, then
    /// each arm.
    private mutating func write(_ match: borrowing CheckedMatch, depth: borrowing Int) {
        // Write the subject.
        line("subject %\(match.subject.index)", depth)
        write(match.value, depth: depth + 1)

        // Write the arms in order.
        for arm in match.arms {
            line(arm.test.alternatives.isEmpty ? "else" : "arm", depth)
            write(arm, depth: depth + 1)
        }
    }

    /// Writes the patterns of `arm`, each with the names it declares under it, then its guard and its body.
    private mutating func write(_ arm: borrowing CheckedArm, depth: borrowing Int) {
        // Write each pattern, with the guard's names apart from the body's.
        for alternative in arm.test.alternatives {
            line("pattern \(text(of: alternative.pattern))", depth)
            if !alternative.guardNames.isEmpty {
                line("guard names", depth + 1)
                write(alternative.guardNames, depth: depth + 2)
            }
            if !alternative.entry.isEmpty {
                line("body names", depth + 1)
                write(alternative.entry, depth: depth + 2)
            }
        }

        // Write what must hold beside them, and what the arm runs.
        if let condition = arm.test.condition {
            line("where", depth)
            write(condition, depth: depth + 1)
        }
        line("then", depth)
        write(arm.body, depth: depth + 1)
    }

    /// `pattern` as the source could write it, with `_` for each name.
    private func text(of pattern: borrowing CheckedPattern) -> String {
        switch pattern {
        case .any:
            return "_"
        case .integer(let value, _, _):
            return "\(value)"
        case .bool(let value, _):
            return "\(value)"
        case .enumCase(let variant, _, let payload, _):
            let parts = payload.map { text(of: $0) }.joined(separator: ", ")
            return ".\(variant.name)" + (parts.isEmpty ? "" : "(\(parts))")
        }
    }

    /// What an expression of `kind` does, without the expressions it holds, such as `binary add` or `integer 3`.
    private func head(of kind: consuming CheckedExprKind) -> String {
        switch kind {
        case .integerLiteral(let value, _):
            "integer \(value)"
        case .floatLiteral(let value, let type):
            "float \(type.text(of: value))"
        case .boolLiteral(let value):
            "bool \(value)"
        case .place(_, let use):
            "value \(participle(of: use))"
        case .copy:
            "copy"
        case .consume:
            "consume"
        case .arrayCount(_, let count, _):
            "count \(count)"
        case .discriminant:
            "discriminant"
        case .unary(let op, _):
            "unary \(op)"
        case .binary(let op, _, _):
            "binary \(op)"
        case .shortCircuit(let op, _, _):
            "binary \(op)"
        case .call(let callee, _):
            "call \(text(of: callee))"
        case .if:
            "if"
        case .match:
            "when"
        case .block:
            "block"
        case .arrayLiteral:
            "array"
        case .filledArray:
            "filled array"
        }
    }

    /// What a position does with a place written bare, as a word after `value`, such as `value moved`.
    private func participle(of use: borrowing PlaceUse) -> String {
        switch use {
        case .copy:
            "copied"
        case .move:
            "moved"
        case .lend:
            "lent"
        case .borrow:
            "borrowed"
        case .lendForChange:
            "lent for change"
        case .handOn:
            "handed on"
        }
    }

    /// Writes a branch of an `if` or a match, or a block: its statements, then `value` and the expression that gives
    /// it, where it gives one.
    private mutating func write(_ branch: borrowing CheckedBranch, depth: borrowing Int) {
        // Write the statements in order.
        write(branch.statements, depth: depth)

        // Write the value they end in.
        if let value = branch.value {
            line("value", depth)
            write(value, depth: depth + 1)
        }
    }

    /// Writes a call's argument as the source would write it: an owned value as its expression, and a borrowed value
    /// or a mutable place under `&` or `mutable`.
    private mutating func write(_ argument: consuming CheckedArgument, depth: borrowing Int) {
        switch argument {
        case .owned(let value):
            write(value, depth: depth)
        case .borrowed(let value):
            line("&", depth)
            write(value, depth: depth + 1)
        case .mutable(let place):
            line("mutable", depth)
            write(place, depth: depth + 1)
        }
    }

    /// Writes a place as its root, then each step and where the source names the place it leads to, such as
    /// `place %0 @3:1-3:2 .1 @3:1-3:7 [of 4] @3:1-3:10`. A value that no local holds is written under the line, and
    /// each element's index under it in turn.
    private mutating func write(_ place: borrowing CheckedPlace, depth: borrowing Int) {
        // Describe the steps from the root to the place.
        let steps = place.steps.map { step in
            switch step {
            case .field(let index, _, _, let range):
                " .\(index) \(range.dumpText)"
            case .payload(let variant, let index, let range):
                " .\(variant.name)[\(index)] \(range.dumpText)"
            case .element(_, let count, let range):
                " [of \(count)] \(range.dumpText)"
            }
        }.joined()

        // Write the root with the steps after it, and the value it is reached through under it.
        switch place.root {
        case .local(let local, let range):
            line("place %\(local.index) \(range.dumpText)\(steps)", depth)
        case .temporary(let value):
            line("place temporary\(steps)", depth)
            write(value, depth: depth + 1)
        case .pointee(let pointer, let range):
            line("place pointee \(range.dumpText)\(steps)", depth)
            write(pointer, depth: depth + 1)
        }

        // Write each index, in the order of its step.
        for case .element(let index, _, _) in place.steps {
            write(index, depth: depth + 1)
        }
    }

    /// Adds `text` as a line, indented two spaces for each level of `depth`.
    private mutating func line(_ text: borrowing String, _ depth: borrowing Int) {
        lines.append(String(repeating: "  ", count: depth) + text)
    }

    /// What a call calls: `builtin` and a built-in's name, or a function's qualified name, quoted.
    private func text(of callee: borrowing Callee) -> String {
        switch callee {
        case .builtin:
            "builtin \(quoted(callee.name(in: program.functions)))"
        case .function(let id):
            quoted(program.functions[id].qualifiedName)
        }
    }

    private func quoted(_ name: borrowing String) -> String {
        "\"\(name)\""
    }
}
