import RayoCheckedModule
import RayoIR

/// A module in which no body has an ownership error, with the end of each access and local written into its IR.
/// Only the ownership checks can make one, so a stage that takes one never sees unchecked IR.
public struct OwnershipCheckedModule: Sendable {
    public private(set) var ir: IRModule

    init(ir: consuming IRModule) {
        self.ir = consume ir
    }

    /// Drops every function but those of `kept`, which must hold each function that the body of another of them calls.
    public mutating func keep(only kept: borrowing Set<FunctionID>) {
        ir.keep(only: kept)
    }
}
