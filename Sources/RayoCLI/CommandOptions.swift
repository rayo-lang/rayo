import ArgumentParser

/// Prepare paths and check single-value options before ArgumentParser decodes a command.
package enum CommandOptions {
    case compiler
    case driver

    /// An option spelling in a filename position requires an explicit terminator.
    private func recognizes(_ name: borrowing Substring) -> Bool {
        switch name {
        case "--", "-h", "--help", "--help-hidden", "--debug", "--release":
            true
        case "--linker":
            self == .driver
        case "--parse", "--check", "--emit", "-o", "--library", "--module-name":
            self == .compiler
        default:
            false
        }
    }

    package func prepare(_ arguments: borrowing [String]) throws(ValidationError) -> [String] {
        var prepared: [String] = []
        var seen: Set<Substring> = []
        for index in arguments.indices {
            // Leave positional arguments after the terminator untouched.
            let argument = arguments[index]
            if argument == "--" {
                prepared += arguments[index...]
                break
            }
            guard argument.hasPrefix("-") else {
                prepared.append(argument)
                continue
            }

            // Protect dash-prefixed paths using ArgumentParser's attached value and terminator syntax.
            let name = argument.prefix { $0 != "=" }
            if !recognizes(name) {
                if self == .compiler, prepared.last == "-o" {
                    prepared[prepared.count - 1] = "-o=" + argument
                    continue
                }
                if index == arguments.count - 1 {
                    prepared.append("--")
                }
                prepared.append(argument)
                continue
            }

            // Reject empty and repeated values before parsing can discard them.
            guard argument != name + "=" else {
                throw ValidationError("Empty value for '\(name)'.")
            }
            guard seen.insert(name).inserted else {
                throw ValidationError("Repeated option '\(name)'.")
            }
            prepared.append(argument)
        }
        return prepared
    }
}
