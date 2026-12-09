extension CheckedBranch {
    /// Whether running the branch may change a place: it runs a statement, or its value may.
    var mayChangePlaces: Bool {
        !statements.isEmpty || value?.mayChangePlaces == true
    }
}
