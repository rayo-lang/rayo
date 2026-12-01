/// What a parameter that is lent its argument, shared or for change, does with a value that no local holds, which
/// lies in a temporary that dies with its statement.
package enum LentTemporary: Sendable {
    /// It is lent the temporary, as a built-in's parameter that borrows is.
    case lent
    /// Lending it the temporary isn't supported, as for a function's parameter.
    case unsupported
    /// It refuses the temporary, since the call gives its address, which would outlive it, as `ptr(to:)`'s does.
    case refused
}
