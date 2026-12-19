import ArgumentParser

/// Restrictions shared by the driver and compiler on options that take a single value.
package enum CommandOptions {
    /// ArgumentParser keeps the last value of a repeated option and treats an empty suffix as absent.
    /// Reject both before a later option can redirect output or a filename can become an option value.
    package static func validate(_ arguments: borrowing [String]) throws(ValidationError) {
        var seen: Set<Substring> = []
        for argument in arguments[...] {
            if argument == "--" { break }
            guard argument.hasPrefix("-") else { continue }
            let name = argument.prefix { $0 != "=" }
            guard argument != name + "=" else { throw ValidationError("Empty value for '\(name)'.") }
            guard seen.insert(name).inserted else { throw ValidationError("Repeated option '\(name)'.") }
        }
    }
}
