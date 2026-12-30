import RayoCheckedModule
import RayoDiagnostics

/// Checks that the initializers which a module writes reach a primary one through the `self.init` calls in them.
struct DelegationChecker {
    /// The initializers that each one calls by `self.init`, for each whose body calls any.
    private let callees: [FunctionID: [FunctionID]]

    /// A checker of the functions with `bodies`. One without a body here is a primary initializer, or failed.
    init(of bodies: borrowing [(id: FunctionID, body: CheckedBody)]) {
        let makers = bodies.map { ($0.id, $0.body.selfMakers) }
        callees = Dictionary(uniqueKeysWithValues: makers.filter { !$0.1.isEmpty })
    }

    /// The initializers that call themselves by `self.init`, directly or through others, and never reach a primary one:
    /// the first in the source of each group that does so together.
    var endless: [FunctionID] {
        // Look for groups among those that reach no primary initializer.
        let reaching = reachingPrimary
        var grouped: Set<FunctionID> = []
        var endless: [FunctionID] = []
        for id in callees.keys.sorted(by: { $0.index < $1.index }) where !reaching.contains(id) {
            // One that leads back to itself begins a group, unless one before it did.
            let called = reached(from: id)
            if called.contains(id), !grouped.contains(id) {
                endless.append(id)
                grouped.formUnion(called)
            }
        }
        return endless
    }

    /// The initializers with a call, on some path, that leads to one which calls no other. One that failed counts as
    /// such, since nothing says what it calls.
    private var reachingPrimary: Set<FunctionID> {
        // Find who calls each initializer.
        var callers: [FunctionID: [FunctionID]] = [:]
        for (caller, called) in callees {
            for id in called {
                callers[id, default: []].append(caller)
            }
        }

        // Go back from those that call no other to each that leads there.
        var reaching: Set<FunctionID> = []
        var waiting = callers.keys.filter { callees[$0] == nil }
        while let id = waiting.popLast() {
            let new = callers[id, default: []].filter { reaching.insert($0).inserted }
            waiting += new
        }
        return reaching
    }

    /// The initializers that the calls in `id`, and in those it calls, lead to.
    private func reached(from id: borrowing FunctionID) -> Set<FunctionID> {
        var reached: Set<FunctionID> = []
        var waiting = [copy id]
        while let next = waiting.popLast() {
            waiting += callees[next, default: []].filter { reached.insert($0).inserted }
        }
        return reached
    }
}
