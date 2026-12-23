import ArgumentParser

/// How a command line asks for help: with `-h` or `--help`.
package enum HelpRequest {
    /// The names as the help lists them, for the configuration of a command.
    package static let names: NameSpecification = [.customLong("h", withSingleDash: true), .long]

    /// `arguments`, with each `-h` before a `--` spelled out as `--help`. ArgumentParser would take `-h` as a short
    /// name, and find it in every word that starts with a dash and holds an `h`, such as `-check`.
    package static func spelledOut(in arguments: borrowing [String]) -> [String] {
        let end = arguments.firstIndex(of: "--") ?? arguments.endIndex
        return arguments[..<end].map { $0 == "-h" ? "--help" : $0 } + arguments[end...]
    }
}
