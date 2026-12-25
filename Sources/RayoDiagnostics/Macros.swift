/// Gives an enum of diagnostic codes a `number`, a `message` and a `severity`, made from the `@Code` on each of its
/// cases.
@attached(member, names: named(number), named(message), named(severity))
public macro Diagnostics() = #externalMacro(module: "RayoDiagnosticsMacros", type: "DiagnosticsMacro")

/// Gives a case of a `@Diagnostics` enum its number, and its message as an error, in which `{label}` stands for the
/// case's value of that label, and `{label.property}` for that property of the value.
@attached(peer)
public macro Code(_ number: Int, error message: String) =
    #externalMacro(module: "RayoDiagnosticsMacros", type: "CodeMacro")

/// Gives a case of a `@Diagnostics` enum its number, and its message as a warning, as the `@Code` for an error does.
@attached(peer)
public macro Code(_ number: Int, warning message: String) =
    #externalMacro(module: "RayoDiagnosticsMacros", type: "CodeMacro")
