/// The arguments of a call beside the parameters that take them, in the order the call passes them. Making it copies
/// none of them.
struct ArgumentPairs<Argument>: RandomAccessCollection {
    private let parameters: [Parameter]
    private let arguments: [Argument]

    /// Pairs `arguments` with `parameters`, or gives nil where the call passes too few or too many.
    init?(_ arguments: consuming [Argument], with parameters: consuming [Parameter]) {
        guard arguments.count == parameters.count else {
            return nil
        }
        self.parameters = parameters
        self.arguments = arguments
    }

    var startIndex: Int { arguments.startIndex }
    var endIndex: Int { arguments.endIndex }

    subscript(position: Int) -> (parameter: Parameter, argument: Argument) {
        (parameter: parameter(at: position), argument: argument(at: position))
    }

    /// The parameter that takes the argument at `position`.
    func parameter(at position: borrowing Int) -> Parameter {
        parameters[position]
    }

    /// The argument at `position`, apart from the parameter that takes it.
    func argument(at position: borrowing Int) -> Argument {
        arguments[position]
    }
}
