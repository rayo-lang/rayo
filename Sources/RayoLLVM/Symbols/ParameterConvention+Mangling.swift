import RayoCheckedModule

/// The letter a symbol writes before a parameter's type for how the parameter takes its argument.
extension ParameterConvention {
    /// `R` for `&`, `W` for `mutable &`, and nothing where the parameter owns its argument.
    var mangledCode: String {
        switch self {
        case .owned:
            ""
        case .borrowed:
            "R"
        case .mutable:
            "W"
        }
    }
}
