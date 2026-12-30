import RayoCheckedModule
import RayoDiagnostics

/// Checks that the initializers of a module's structs reach a primary one through the `self.init` calls in them.
struct DelegationChecker {
    /// The initializers whose bodies call any by `self.init`, in the order of their IDs.
    private let callers: [FunctionID]
    /// The initializers that each of `callers` calls, by their places in it, nil for one that calls no other.
    private let callees: [[Int?]]

    /// A checker of the initializers with `bodies`, in the order of their IDs. One that they call and that has no body
    /// here is a primary initializer, or failed.
    init(of bodies: borrowing [(id: FunctionID, body: CheckedBody)]) {
        // Keep the initializers that call another.
        let delegating = bodies.map { (id: $0.id, called: $0.body.functionsMakingSelf) }.filter { !$0.called.isEmpty }
        callers = delegating.map(\.id)

        // Find each one that they call among them.
        let places = Dictionary(uniqueKeysWithValues: zip(callers, callers.indices))
        callees = delegating.map { $0.called.map { places[$0] } }
    }

    /// The initializers that call themselves by `self.init`, directly or through others, and never reach a primary one:
    /// the first in the source of each group whose members all lead to one another, the groups in any order.
    var endless: [FunctionID] {
        // One that calls an initializer which calls no other reaches a primary one. One that failed counts as such,
        // since nothing says what it calls.
        var reachesPrimary = callees.map { $0.contains(nil) }

        // Judge each group after those that it calls.
        let calls = callees.map { $0.compactMap(\.self) }
        var endless: [FunctionID] = []
        for group in CycleSearch.groups(of: calls) {
            // Where one member reaches a primary initializer, the others do through it.
            let isReaching = group.members.contains { member in
                reachesPrimary[member] || calls[member].contains { reachesPrimary[$0] }
            }
            for member in group.members {
                reachesPrimary[member] = isReaching
            }

            // Keep the first of a group that has no way out.
            if group.isCycle, !isReaching, let first = group.members.min() {
                endless.append(callers[first])
            }
        }
        return endless
    }
}
