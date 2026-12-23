import ArgumentParser

/// How a command line asks for help: with `-h` or `--help`.
package enum HelpRequest {
    /// The names as the help lists them, for the configuration of a command.
    package static let names: NameSpecification = [.customLong("h", withSingleDash: true), .long]

    /// Parses `arguments` with `parse`, and has it show the help where they hold a `-h` that it can't take otherwise.
    /// ArgumentParser would take `-h` as a short name, and find it in every word that starts with a dash and holds an
    /// `h`, such as `-check`.
    package static func parsing<Command>(
        _ arguments: [String],
        with parse: ([String]) throws -> Command,
    ) throws -> Command {
        do {
            return try parse(arguments)
        } catch {
            // A `-h` that is an option's value, or comes after a `--`, asks for nothing.
            guard arguments.prefix(while: { $0 != "--" }).contains("-h") else {
                throw error
            }
            return try parse(arguments.map { $0 == "-h" ? "--help" : $0 })
        }
    }
}
