import RayoCheckedProgram
import RayoDiagnostics
import RayoIR
import RayoOwnership
import Testing

/// What the ownership stage makes of the program of `source`, as the pipeline runs it: the program with the end of each
/// access and the retirement of each local written into each function that passes every check, and the errors the
/// checks report, under the ID of each function that has any.
func checked(_ source: String) throws -> (program: IRProgram, errors: [FunctionID: [Diagnostic]]) {
    OwnershipChecker.check(try program(of: source))
}

/// The errors the ownership checks report in `source`, in source order, each as a line of its position, code and
/// message, then a line for each of its notes, as `rayoc` prints them without the file's path.
func errors(in source: String) throws -> [String] {
    let (_, errors) = try checked(source)
    let byFunction = errors.sorted { $0.key.index < $1.key.index }.flatMap(\.value)
    return byFunction.inSourceOrder.flatMap { [$0.description] + $0.notes }
}

/// The function `name` of `source`, such as `main()`, as the IR's text writes it once the ownership stage has ended
/// its accesses and retired its locals. The text leaves out source ranges, which bear on neither.
func ended(_ name: String = "main()", in source: String) throws -> String {
    let (program, errors) = try checked(source)
    let function = try program.function(named: name)
    try #require(errors[function] == nil, "\(errors[function] ?? [])")

    // The function's text runs from its header to the first line that closes it.
    let lines = IRPrinter.text(of: program).split(separator: "\n")
    let start = try #require(lines.firstIndex { $0.hasPrefix("func \"main.\(name)\"") })
    let end = try #require(lines[start...].firstIndex(of: "}"))
    return lines[start...end].joined(separator: "\n").replacing(/\ @\d+:\d+-\d+:\d+/, with: "")
}
