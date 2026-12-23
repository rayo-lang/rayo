import RayoCheckedModule
import RayoDiagnostics
import RayoIR
import RayoOwnership
import Testing

/// What the ownership stage makes of the program of `source`: the program it ends, and each function's errors.
func checked(_ source: borrowing String) throws -> (program: IRModule, errors: [FunctionID: [Diagnostic]]) {
    OwnershipChecker.check(try program(of: source))
}

/// The errors the ownership checks report in `source`, in source order, each as a line of its position, code and
/// message, then a line for each of its notes, as `rayoc` prints them without the file's path.
func errors(in source: borrowing String) throws -> [String] {
    let (_, errors) = try checked(source)
    return errors.values.flatMap(\.self).inSourceOrder.flatMap { [$0.description] + $0.notes.map(\.description) }
}

/// The function `name` of `source`, such as `main()`, as the IR's text writes it once the ownership stage has ended
/// its accesses and retired its locals. The text leaves out source ranges, which bear on neither.
func ended(_ name: borrowing String = "main()", in source: borrowing String) throws -> String {
    // The function must pass every check.
    let (program, errors) = try checked(source)
    let function = try program.function(named: name)
    try #require(errors[function] == nil, "\(errors[function] ?? [])")

    // The function's text runs from its header to the first line that closes it.
    let lines = IRPrinter.text(of: program).split(separator: "\n")
    let header = "func \"\(program.functions[function].qualifiedName)\""
    let start = try #require(lines.firstIndex { $0.hasPrefix(header) })
    let end = try #require(lines[start...].firstIndex(of: "}"))
    return lines[start...end].joined(separator: "\n").replacing(/\ @\d+:\d+-\d+:\d+/, with: "")
}
