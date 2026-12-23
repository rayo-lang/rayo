import ArgumentParser

extension Array {
    /// Checks that a command line gave at most one of the values an option or a set of flags takes. ArgumentParser
    /// would keep the last one and drop the rest, so what is allowed once is declared as an array.
    package func requireAtMostOne() throws(ValidationError) {
        // One value, or none, is what the declaration means.
        guard count > 1 else {
            return
        }

        // Name the values, since the option they are for has a name only where it is declared.
        let (first, second) = ("\(self[0])", "\(self[1])")
        throw ValidationError(
            first == second
                ? "Got '\(first)' twice, where one is allowed."
                : "Got both '\(first)' and '\(second)', where one is allowed.",
        )
    }
}
