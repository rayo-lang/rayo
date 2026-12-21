/// A function that crosses between a program and its runtime: one the runtime defines for the program's code to call,
/// or the program's `main`, which the runtime's entry point calls.
enum RuntimeFunction: CaseIterable {
    /// The program's `main`, which takes nothing and returns nothing.
    case main
    /// The function that writes a panic's message to standard error and ends the program with the panic exit code. It
    /// takes a pointer to the message's bytes and their count as an Int.
    case panic

    /// The symbol the program and the runtime name the function by. No other function of a program has one of these:
    /// a Rayo function's mangled symbol starts with a `.`, and a C name holds none.
    var symbol: String {
        switch self {
        case .main:
            "rayo.main"
        case .panic:
            "rayo.panic"
        }
    }
}
