import RayoCheckedModule
import RayoSource

/// Writes Rayo IR as text for a person to read, as `rayoc --emit=ir` prints it.
///
/// The dump lists structs and enums, the entry point, and then functions in ID order. Each function name
/// includes its module and parameter types. Each block ends with a jump, a branch, a return, or `unreachable`.
/// A place that ends in `.discriminant` is an enum's tag. A `switch_int` lists integer values and their blocks,
/// followed by the fallback block. `%1[%3...]` is the elements that a loop has left in the array in `%1`, from the
/// index in `%3` on: `move_next` takes the first of them and adds 1 to the index, and `drop` destroys them all, last
/// first.
///
/// `destroy %0` runs the `deinit`s of the value in `%0`, on every path to it, and `destroy %0 if %4` runs them where
/// the flag `%4` is true. Before the ownership stage, each reads `destroy %0 if held`, or `destroy parts of %0 if held`
/// where the value's own `deinit` is what runs. `destroy %0.some[0] if %0 is .some` tests first which case the enum in
/// `%0` holds. `displace %0 into %3` takes out the value that the next statement replaces, so that it is destroyed
/// after that.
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
/// declares ends in where it declares its name, and one that refers to a statement's subject, which has no name, in
/// where the source writes the subject. A statement's own range comes last on its line, after its
/// destination's and its operands'.
public enum IRPrinter {
    /// `program` as text.
    public static func text(of program: borrowing IRModule) -> String {
        var sections = program.types.declared.map { $0.declarationLines.joined(separator: "\n") + "\n" }
        if let main = program.product.main {
            sections.append("main \(quoted(program.functions[main].qualifiedName))\n")
        }

        // Each function, the program's own first.
        for id in program.functions.ids(listingFirst: program.name) {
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

    /// A local's declaration, such as `param %0 x: &Int @1:8-1:9`, `temp %1: Bool` or `temp ref %2: Enemy`.
    private static func text(of local: consuming IRLocal, id: borrowing Int) -> String {
        switch local {
        case .source(let name, let kind, let type, let range):
            "\(kind.keyword) %\(id) \(name): \(kind.spelling(of: type)) \(range.dumpText)"
        case .reference(let name, let referent, let lend, let range):
            "\(lend == .shared ? "ref" : "ref var") %\(id)\(name.map { " \($0)" } ?? ""): \(referent) \(range.dumpText)"
        case .temporary(let type):
            "temp %\(id): \(type)"
        case .temporaryReference(let referent, let isTaken):
            "temp \(isTaken ? "taken " : "")ref %\(id): \(referent)"
        }
    }

    private static func text(of statement: consuming Statement, in program: borrowing IRModule) -> String {
        switch statement {
        case .declare(let local):
            "declare %\(local.index)"
        case .retire(let local):
            "retire %\(local.index)"
        case .compute(let destination, let value, let range):
            "\(text(of: destination)) = \(text(of: value, in: program)) \(range.dumpText)"
        case .begin(let id, let access):
            "begin \(text(of: id)) \(text(of: access))"
        case .end(let id):
            "end \(text(of: id))"
        case .depend(let place, let id):
            "depend \(text(of: place)) on \(text(of: id))"
        case .keepInUse(let local):
            "keep_in_use %\(local.index)"
        case .leaveOnOtherTarget(let path):
            text(of: path, in: program)
        case .forkOnOtherTargets(let fork):
            text(of: fork, in: program)
        case .drop(let elements, let range):
            "drop \(text(of: elements)) \(range.dumpText)"
        case .destroy(let destruction):
            text(of: destruction)
        case .displace(let place, let temporary, let range):
            "displace \(text(of: place)) \(range.dumpText) into %\(temporary.index)"
        }
    }

    /// The path of a run on another target, as the places it overwrites, then what ends its scopes and where it goes,
    /// such as `leave_on_other_target @3:5-3:10 overwriting %0.1; destroy %2 if held @2:9-2:10; goto bb3`.
    private static func text(of path: borrowing OtherTargetPath, in program: borrowing IRModule) -> String {
        let places = path.overwritten.map { text(of: $0) }.joined(separator: ", ")
        let start = "leave_on_other_target \(path.range.dumpText)" + (places.isEmpty ? "" : " overwriting \(places)")
        let ending = path.ending.map { [program = copy program] in text(of: $0, in: program) }
        return ([start] + ending + [text(of: path.terminator)]).joined(separator: "; ")
    }

    /// Where the runs on other targets part, as what each of them does, then where each jump they make and the end of
    /// their branches go, such as `fork_on_other_targets reading %0; other: return; other: same; return: destroy %2 if
    /// held @2:9-2:10, return; end: goto bb3`.
    private static func text(of fork: borrowing OtherTargetFork, in program: borrowing IRModule) -> String {
        let jumps: [RunJump] = [.return, .break, .continue]
        let exits = jumps.compactMap { jump in
            fork.exits[jump].map { [program = copy program] exit in
                let steps = exit.ending.map { text(of: $0, in: program) } + [text(of: exit.terminator)]
                return "\(jump): " + steps.joined(separator: ", ")
            }
        }
        let parts = ["fork_on_other_targets \(fork.runs)"] + exits + ["end: goto bb\(fork.end.index)"]
        return parts.joined(separator: "; ")
    }

    /// A destruction, such as `destroy %0 @2:3-2:6`, `destroy %0 if %4 @2:3-2:6` where a flag decides it, `destroy
    /// %0.some[0] if %0 is .some @2:3-2:6` where the enum's case does, or `destroy parts of %0 if held @2:3-2:6` before
    /// the ownership stage works out what is held.
    private static func text(of destruction: borrowing Destruction) -> String {
        // Write what decides it, in the order that the program asks.
        var conditions = destruction.cases.map { "\(text(of: $0.place)) is .\($0.variant.name)" }
        switch destruction.condition {
        case .held:
            conditions.append("held")
        case .always:
            break
        case .flagged(let flag):
            conditions.append("%\(flag.index)")
        }

        // Write it after what is destroyed.
        let extent = destruction.extent == .parts ? "parts of " : ""
        let condition = conditions.isEmpty ? "" : " if \(conditions.joined(separator: " and "))"
        return "destroy \(extent)\(text(of: destruction.place))\(condition) \(destruction.range.dumpText)"
    }

    /// The elements a loop has left in an array, as the array's local and the one that holds the first's index, such
    /// as `%1[%3...]`.
    private static func text(of elements: borrowing RemainingElements) -> String {
        "%\(elements.array.index)[%\(elements.counter.index)...]"
    }

    /// What an access does, and the place it reaches, such as `read %0.1 @2:3-2:6`, then `addressed` where its callee
    /// may keep the place's address.
    private static func text(of access: borrowing Access) -> String {
        let text = "\(access.kind.rawValue) \(text(of: access.place)) \(access.range.dumpText)"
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
        return "\(text(of: destination.place)) \(destination.range.dumpText)"
    }

    private static func text(of value: consuming Rvalue, in program: borrowing IRModule) -> String {
        switch value {
        case .operand(let operand):
            "operand \(text(of: operand))"
        case .unary(let op, let operand):
            "\(op) \(text(of: operand))"
        case .binary(let op, let left, let right):
            "\(op) \(text(of: left)), \(text(of: right))"
        case .call(let callee, let arguments):
            "call \(text(of: callee, in: program))(\(arguments.map(text(of:)).joined(separator: ", ")))"
        case .array(let elements, let element):
            "array of \(element)(\(list(elements)))"
        case .filledArray(let value, let count):
            "fill \(count) of \(text(of: value))"
        case .index(let operand, let count):
            "index \(text(of: operand)) below \(count)"
        case .nextElement(let elements):
            "move_next \(text(of: elements))"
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
        case .constant(.float(let value, let type)):
            "\(type) \(type.text(of: value))"
        case .constant(.bool(let value)):
            "\(value)"
        case .read(let place, let range):
            "read \(text(of: place)) \(range.dumpText)"
        case .move(let place, let range):
            "move \(text(of: place)) \(range.dumpText)"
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

    private static func list(_ operands: borrowing [Operand]) -> String {
        operands.map(text(of:)).joined(separator: ", ")
    }

    private static func quoted(_ name: borrowing String) -> String {
        "\"\(name)\""
    }
}
