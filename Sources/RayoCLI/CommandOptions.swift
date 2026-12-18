import ArgumentParser

/// Restrictions shared by the driver and compiler on options that take a single value.
package enum CommandOptions {
    /// Reject duplicate options and empty values before ArgumentParser can discard them.
    package static func validate(_ arguments: borrowing [String]) throws(ValidationError) {
        var seen: Set<Substring> = []
        for argument in arguments[...] {
            // Ignore positional arguments and everything after the option terminator.
            if argument == "--" { break }
            guard argument.hasPrefix("-") else { continue }

            // Reject an empty value before the parser can take the filename in its place.
            let name = argument.prefix { $0 != "=" }
            guard argument != name + "=" else { throw ValidationError("Empty value for '\(name)'.") }

            // Compare names alone so a second value cannot override the first.
            guard seen.insert(name).inserted else { throw ValidationError("Repeated option '\(name)'.") }
        }
    }
}
