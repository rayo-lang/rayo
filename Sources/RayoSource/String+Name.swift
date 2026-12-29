extension String {
    /// The word of a name that is written as the source has to write it, with a keyword in backticks. An argument's
    /// label and a symbol hold the word alone.
    public var withoutBackticks: String {
        // Only a keyword is in backticks, one at each end.
        guard hasPrefix("`") else {
            return self
        }
        return String(dropFirst().dropLast())
    }
}
