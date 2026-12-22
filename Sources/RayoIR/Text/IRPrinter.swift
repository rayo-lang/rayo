import RayoCheckedModule
import RayoSource

/// Writes Rayo IR as text for a person to read, as `rayoc --emit=ir` prints it.
///
/// The dump lists structs and enums, the entry point, and then functions in ID order. Each function name
/// includes its module and parameter types. Each block ends with a jump, a branch, a return, or `unreachable`.
/// A `discriminant` reads an enum's tag. A `switch_int` lists integer values and their destination blocks,
/// followed by the fallback block.
///
/// ```
/// struct Pair {
///   count: Int
///   flag: Bool
/// }
///
/// main "main.main()"
///
/// init "main.Pair(count: Int, flag: Bool)"(count: Int, flag: Bool) -> Pair
///
/// func "main.main()"() -> Void {
///   var %0 x: Int @2:9-2:10
///   temp %1: Bool
/// bb0:
///   declare %0
///   %0 @2:9-2:10 = operand 1 @2:13-2:14
///   declare %1
///   %1 @3:4-3:9 = less read %0 @3:4-3:5, 3 @3:4-3:9
///   branch read %1 @3:4-3:9, bb1, bb2
/// bb1:
///   retire %1
///   begin a0 read %0 @4:11-4:12
///   _ = call "main.show(_: &Int)"(a0) @4:6-4:13
///   end a0
///   retire %0
/// ...
/// }
/// ```
///
/// Each local, access and block is numbered by its ID, and a source range is written `line:column-line:column` after
/// an `@`, and after `#` and its file's index where it lies in a file other than the compiled one. A local the source
/// declares ends in where it declares its name. A statement's own range comes last on its line, after its
/// destination's and its operands'.
public enum IRPrinter {
    /// `program` as text.
    public static func text(of program: borrowing IRModule) -> String {
        var sections = program.types.structs.map { $0.declarationLines.joined(separator: "\n") + "\n" }
        if let main = program.main {
            sections.append("main \(quoted(program.functions[main].qualifiedName))\n")
        }

        // Each function, in the order of its ID.
        for id in program.functions.ids {
            sections.append(text(of: program.functions[id], body: program.bodies[id], in: program))
        }
        return sections.joined(separator: "\n")
    }

    /// A function's declaration, followed, where it has a body, by its locals and its blocks.
    private static func text(
        of function: borrowing FunctionDeclaration,
        body: consuming IRBody?,
        in program: borrowing IRModule
    ) -> String {
        let parameters = function.parameters.map(\.description).joined(separator: ", ")
        let header = "\(function.kind.keyword) \(quoted(function.qualifiedName))(\(parameters)) -> \(function.result)"
        guard let body else {
            return header + "\n"
        }

        // Each local on a line, then each block under its label.
        let locals = body.locals.enumerated().map { "  \(text(of: $1, id: $0))\n" }.joined()
        let blocks = body.blocks.enumerated().map { index, block in
            let statements = block.statements.map { "  \(text(of: $0, in: program))\n" }.joined()
            return "bb\(index):\n\(statements)  \(text(of: block.terminator))\n"
        }
        return "\(header) {\n\(locals)\(blocks.joined())}\n"
    }

    /// A local's declaration, such as `param %0 x: &Int @1:8-1:9` or `temp %1: Bool`.
    private static func text(of local: consuming IRLocal, id: borrowing Int) -> String {
        switch local {
        case .source(let name, let kind, let type, let range):
            "\(kind.keyword) %\(id) \(name): \(kind.spelling(of: type)) \(text(of: range))"
        case .reference(let name, let referent, let kind, let range):
            "\(kind == .read ? "ref" : "ref var") %\(id) \(name): \(referent) \(text(of: range))"
        case .temporary(let type):
            "temp %\(id): \(type)"
        }
    }

    private static func text(of statement: consuming Statement, in program: borrowing IRModule) -> String {
        switch statement {
        case .declare(let local):
            "declare %\(local.index)"
        case .retire(let local):
            "retire %\(local.index)"
        case .compute(let destination, let value, let range):
            "\(text(of: destination)) = \(text(of: value, in: program)) \(text(of: range))"
        case .begin(let id, let access):
            "begin \(text(of: id)) \(text(of: access))"
        case .end(let id):
            "end \(text(of: id))"
        case .depend(let place, let id):
            "depend \(text(of: place)) on \(text(of: id))"
        case .otherTargetRead(let local):
            "other_target_read %\(local.index)"
        }
    }

    /// What an access does, and the place it reaches, such as `read %0.1 @2:3-2:6`, then `addressed` where its callee
    /// may keep the place's address.
    private static func text(of access: borrowing Access) -> String {
        let text = "\(access.kind.rawValue) \(text(of: access.place)) \(text(of: access.range))"
        return access.isAddressed ? text + " addressed" : text
    }

    /// An access as its number, such as `a2`.
    private static func text(of id: borrowing AccessID) -> String {
        "a\(id.index)"
    }

    /// The place a computation stores its value in and where the source names it, or `_` where it drops the value.
    private static func text(of destination: consuming Destination?) -> String {
        guard let destination else {
            return "_"
        }
        return "\(text(of: destination.place)) \(text(of: destination.range))"
    }

    private static func text(of value: consuming Rvalue, in program: borrowing IRModule) -> String {
        switch value {
        case .operand(let operand):
            "operand \(text(of: operand))"
        case .discriminant(let subject, _):
            "discriminant \(text(of: subject))"
        case .unary(let op, let operand):
            "\(name(of: op)) \(text(of: operand))"
        case .binary(let op, let left, let right):
            "\(name(of: op)) \(text(of: left)), \(text(of: right))"
        case .call(let callee, let arguments):
            "call \(text(of: callee, in: program))(\(arguments.map(text(of:)).joined(separator: ", ")))"
        case .array(let elements, let element):
            "array of \(element)(\(list(elements)))"
        case .filledArray(let value, let count):
            "fill \(count) of \(text(of: value))"
        case .index(let operand, let count):
            "index \(text(of: operand)) below \(count)"
        }
    }

    /// What a call calls: `builtin` and a built-in's name, or a function's qualified name, quoted. A built-in that
    /// takes values of any type, such as `ptr(to:)`, has its parameters written out after its name, unquoted, as a
    /// declaration writes them, such as `builtin ptr(to: mutable &Int)`, and a cast, whose parameters don't fix its
    /// result, has its result after them, such as `builtin cast(_: *Int) -> *UInt8`.
    private static func text(of callee: consuming Callee, in program: borrowing IRModule) -> String {
        let name = callee.name(in: program.functions)
        return switch callee {
        case .builtin(.conversion):
            "builtin \(quoted(name))"
        case .builtin(.address),
            .builtin(.advanced),
            .builtin(.distance):
            "builtin \(name)"
        case .builtin(.cast(_, let target)):
            "builtin \(name) -> \(RayoType.pointer(target))"
        case .function(let id):
            quoted(program.functions[id].qualifiedName)
        }
    }

    private static func text(of terminator: consuming Terminator) -> String {
        switch terminator {
        case .goto(let target):
            "goto bb\(target.index)"
        case .branch(let condition, let then, let otherwise):
            "branch \(text(of: condition)), bb\(then.index), bb\(otherwise.index)"
        case .switchInt(let value, let targets, let fallback):
            switchText(value, targets, fallback)
        case .return(let result?):
            "return \(text(of: result))"
        case .return(nil):
            "return"
        case .unreachable:
            "unreachable"
        }
    }

    private static func switchText(
        _ value: borrowing Operand,
        _ targets: borrowing [SwitchTarget],
        _ fallback: borrowing BlockID,
    ) -> String {
        let cases = targets.map { "\($0.value): bb\($0.block.index)" }
        let edges = cases + ["otherwise: bb\(fallback.index)"]
        return "switch_int \(text(of: copy value)) [\(edges.joined(separator: ", "))]"
    }

    private static func text(of argument: consuming CallArgument) -> String {
        switch argument {
        case .operand(let operand):
            text(of: operand)
        case .access(let id):
            text(of: id)
        }
    }

    private static func text(of operand: consuming Operand) -> String {
        switch operand {
        // An Int is written on its own, and an integer of another type after its type's name.
        case .constant(.integer(let value, .int)):
            "\(value)"
        case .constant(.integer(let value, let type)):
            "\(type) \(value)"
        case .constant(.bool(let value)):
            "\(value)"
        case .read(let place, let range):
            "read \(text(of: place)) \(text(of: range))"
        case .move(let place, let range):
            "move \(text(of: place)) \(text(of: range))"
        }
    }

    /// A place as its local's number, after `*` where it lies at the address the local holds, then the field or the
    /// element each step leads into, such as `%2.1[0][%3]` or `*%4.0`, where `[%3]` is the element at the index the
    /// local `%3` holds.
    private static func text(of place: borrowing Place) -> String {
        let steps = place.steps.map { step in
            switch step {
            case .field(let index):
                ".\(index)"
            case .discriminant:
                ".discriminant"
            case .payload(let variant, let index):
                ".\(variant.name)[\(index)]"
            case .element(let index):
                "[\(index)]"
            case .elementAt(let local):
                "[%\(local.index)]"
            }
        }
        let root = switch place.root {
        case .local(let local):
            "%\(local.index)"
        case .pointee(let holder),
            .referent(let holder):
            "*%\(holder.index)"
        }
        return root + steps.joined()
    }

    private static func text(of range: borrowing SourceLocation) -> String {
        let file = range.file == .compiled ? "" : "#\(range.file.index) "
        return "@\(file)\(range.start.line):\(range.start.column)-\(range.end.line):\(range.end.column)"
    }

    private static func list(_ operands: borrowing [Operand]) -> String {
        operands.map(text(of:)).joined(separator: ", ")
    }

    private static func quoted(_ name: borrowing String) -> String {
        "\"\(name)\""
    }

    private static func name(of op: borrowing IRUnaryOperator) -> String {
        switch op {
        case .negate:
            "negate"
        case .not:
            "not"
        }
    }

    private static func name(of op: borrowing IRBinaryOperator) -> String {
        switch op {
        case .add:
            "add"
        case .subtract:
            "subtract"
        case .multiply:
            "multiply"
        case .divide:
            "divide"
        case .remainder:
            "remainder"
        case .equal:
            "equal"
        case .notEqual:
            "notEqual"
        case .less:
            "less"
        case .lessEqual:
            "lessEqual"
        case .greater:
            "greater"
        case .greaterEqual:
            "greaterEqual"
        }
    }
}
