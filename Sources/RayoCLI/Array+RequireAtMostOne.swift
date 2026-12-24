import ArgumentParser

extension Array {
    /// Checks that a command line gave at most one of `values`, which names what the array holds, such as "linkers".
    /// ArgumentParser would keep the last value and drop the rest, so what is allowed once is declared as an array.
    package func requireAtMostOne(_ values: String) throws(ValidationError) {
        guard count > 1 else {
            return
        }
        throw ValidationError("Got two \(values), '\(self[0])' and '\(self[1])'. Give one.")
    }
}
