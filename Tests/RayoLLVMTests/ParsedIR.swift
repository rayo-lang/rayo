import RayoIR
import Testing

/// What the programs of these tests see in place of std's prelude: its three `print`s, which have no bodies here. The
/// in-process JIT defines each as the test's own function that adds its line to the run's output.
let standInPrelude = """
    func "std.print(_: Int)"(_: Int) -> Void
    func "std.print(_: UInt)"(_: UInt) -> Void
    func "std.print(_: Bool)"(_: Bool) -> Void
    """

/// The executable that `text` writes as Rayo IR, beside the stand-in prelude. Throws where the text isn't Rayo IR or
/// breaks the IR's types, and fails the test where it names no function a run starts at.
func executable(_ text: String) throws -> IRExecutable {
    let program = try IRParser.program(from: text + "\n" + standInPrelude)
    if let violation = IRVerifier.verify(program, from: .ownership) { throw violation }
    return try #require(IRExecutable(program))
}

/// The executable whose `main` computes `value`, an Int, into a temporary and prints it.
func printing(_ value: String) throws -> IRExecutable {
    try executable("""
        main "main.main()"
        func "main.main()"() -> Void {
          temp %0: Int
        bb0:
          %0 @1:1-1:2 = \(value) @1:1-1:2
          \(printInt("%0"))
          return
        }
        """)
}

/// A `main` that takes nothing, returns nothing and does nothing, named as the function a run starts at.
let emptyMain = """
    main "main.main()"
    func "main.main()"() -> Void {
    bb0:
      return
    }
    """
