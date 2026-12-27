extension String {
    /// The text with its last line ended. ArgumentParser ends the last line of a help screen, and not that of an error
    /// or a version.
    package var endingItsLastLine: String {
        hasSuffix("\n") ? self : self + "\n"
    }
}
