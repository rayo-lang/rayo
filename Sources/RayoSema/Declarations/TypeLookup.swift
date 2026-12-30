import RayoCheckedModule

/// What a name finds among a module's types of every kind, which share one namespace.
protocol TypeLookup {
    /// Whether a type of the module is called `name`, whether or not its declaration parsed.
    func isDeclared(_ name: borrowing String) -> Bool

    /// The type called `name`, or nil where no type has the name, or the declaration of the type that has it failed
    /// to parse.
    func type(named name: borrowing String) -> RayoType?

    /// Whether the declaration of the type called `name` failed, so that its uses report nothing more.
    func hasFailed(named name: borrowing String) -> Bool

    /// Whether the declaration of the struct or enum `id` itself failed, whatever else has its name.
    func hasFailed(_ id: borrowing StructID) -> Bool

    /// Whether a body of `owner`, its own or an extension's, declares a type called `name`, which it can't hold, so
    /// that the uses of the name in the type's bodies report nothing more.
    func isRefused(_ name: borrowing String, inBodyOf owner: borrowing RayoType) -> Bool

    /// Whether an array of the type `array` may be written, as one whose size in bytes doesn't fit in an Int may not.
    func admits(_ array: borrowing RayoType) -> Bool
}
