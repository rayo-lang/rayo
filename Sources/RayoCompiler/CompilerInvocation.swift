import RayoLLVM

/// A source file and the single operation requested from `rayoc`.
public struct CompilerInvocation: ~Copyable {
    public enum Output: Sendable {
        /// Stop after parsing and report syntax errors.
        case parse
        /// Check names, types, and ownership without generating object code.
        case check
        /// Print the selected representation if all checks pass.
        case dump(Dump)
        /// Write object code using the selected debug or release mode.
        case objectFile(path: String, build: Build)
    }

    /// The program representation to print after checking succeeds.
    public enum Dump: String, CaseIterable, Sendable {
        /// The program after name resolution and type checking.
        case checked
        /// Rayo IR after ownership checking.
        case ir
    }

    let output: Output
    let path: String

    public init(path: consuming String, output: consuming Output) {
        self.path = consume path
        self.output = consume output
    }
}

private extension Build {
    init?(option: borrowing String) {
        switch option {
        case "--debug":
            self = .debug
        case "--release":
            self = .release
        default:
            return nil
        }
    }
}

private extension CompilerInvocation.Dump {
    init?(option: borrowing String) {
        switch option {
        case "--emit=checked":
            self = .checked
        case "--emit=ir":
            self = .ir
        default:
            return nil
        }
    }
}

extension CompilerInvocation {
    /// Decode a single source path and operation before the compiler starts.
    package init?(arguments: borrowing [String]) {
        // Read each option before the file, each at most once.
        var parses = false
        var checks = false
        var dump: Dump?
        var objectFile: String?
        var build: Build?
        var optionsEnded = false
        var operands = arguments[...]
        while !optionsEnded, operands.count > 1, let option = operands.popFirst() {
            if option == "--" {
                // `--` ends the options, so the operand after it is the file, whatever it is named.
                optionsEnded = true
            } else if option == "--parse", !parses {
                // `--parse` asks for the file to be parsed only.
                parses = true
            } else if option == "--check", !checks {
                // `--check` asks for the file to be checked only.
                checks = true
            } else if let newDump = Dump(option: option), dump == nil {
                // `--emit` asks for what a stage makes of the file to be printed.
                dump = newDump
            } else if let newBuild = Build(option: option), build == nil {
                // A build mode says how the object code is built.
                build = newBuild
            } else if option == "-o", objectFile == nil, operands.count > 1, let path = operands.first,
                      !Self.isOption(path) {
                // `-o` takes the operand after it as the object file's path.
                objectFile = consume path
                operands = operands.dropFirst()
            } else {
                // An option rayoc doesn't take, or one given twice, asks for no compile.
                return nil
            }
        }

        // The one operand left is the source file; before a `--`, an option there leaves the arguments
        // without one.
        guard operands.count == 1, let path = operands.first, optionsEnded || !Self.isOption(path) else {
            return nil
        }

        // Select one output and its build settings.
        let output: Output
        switch (parses, checks, dump, objectFile) {
        // `--parse` alone parses the file; a build mode would change no parse.
        case (true, false, nil, nil) where build == nil:
            output = .parse
        // `--check` alone checks the file; a build mode would change no check.
        case (false, true, nil, nil) where build == nil:
            output = .check
        // `--emit` alone prints a dump; a build mode would change no dump.
        case (false, false, let dump?, nil) where build == nil:
            output = .dump(dump)
        // `-o` alone writes the file's object code, in release mode unless a mode is named.
        case (false, false, nil, let objectFile?):
            output = .objectFile(path: consume objectFile, build: build ?? .release)
        // More than one of them, or none, or a mode without `-o`, ask for no one compile.
        default:
            return nil
        }
        self.init(path: consume path, output: consume output)
    }

    /// Whether `operand` is one of `rayoc`'s options, which leaves the arguments without a file.
    private static func isOption(_ operand: borrowing String) -> Bool {
        ["--parse", "--check", "-o", "--"].contains(operand) || Dump(option: operand) != nil
            || Build(option: operand) != nil
    }
}
