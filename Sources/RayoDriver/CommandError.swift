/// Why a `rayo` command stopped before it could finish.
enum CommandError: Error, Equatable {
    /// `rayoc` didn't compile the file, and ended as the termination says.
    case compileFailed(Termination)
    /// `rayo` couldn't go on, for the reason that the message gives.
    case failed(String)
    /// The task that ran the command was cancelled.
    case cancelled

    /// The code that `rayo` exits with, which is the one of a `rayoc` that didn't compile the file.
    var exitCode: Int32 {
        switch self {
        case .compileFailed(let termination):
            termination.exitCode
        case .failed, .cancelled:
            1
        }
    }

    /// What `rayo` says of the error, or nil where `rayoc` has said it all.
    var message: String? {
        switch self {
        // A `rayoc` that exits on its own writes its errors first.
        case .compileFailed(.exited):
            nil
        // One that a signal or an exception ended couldn't say so.
        case .compileFailed(let termination):
            "rayoc \(termination)"
        case .failed(let reason):
            reason
        // Whoever cancelled the command knows why.
        case .cancelled:
            "the command was cancelled"
        }
    }
}
