import RayoCheckedModule
import RayoSource

/// Opens and leaves scopes, and has them hold what ends with them. Every way out of a scope ends what it holds, so
/// code that leaves several, such as a `return`, ends what each of them holds, the innermost first.
extension FunctionLowering {
    /// Opens a scope.
    mutating func openScope() {
        scopes.append(Scope())
    }

    /// Leaves the innermost scope and goes on after it.
    mutating func closeScope() {
        endHeldValues(downTo: scopes.count - 1)
        scopes.removeLast()
    }

    /// Goes on to `target` and ends the scopes that end before it.
    mutating func jump(to target: consuming JumpTarget) {
        endHeldValues(downTo: target.scopeCount)
        leave(with: .goto(target.block))
    }

    /// Where a jump to `block` goes, where the scopes open now stay open.
    func jumpTarget(_ block: consuming BlockID) -> JumpTarget {
        JumpTarget(block: block, scopeCount: scopes.count)
    }

    /// Ends the current block with `terminator`, which jumps away from it, and goes on in a block of its own that no
    /// path reaches, where the code after the jump is lowered.
    mutating func leave(with terminator: consuming Terminator) {
        let unreached = builder.newBlock()
        builder.end(with: terminator, continuingIn: unreached)
    }

    /// Whether some open scope holds anything, which leaving the function then ends.
    var holdsValues: Bool {
        scopes.contains { !$0.held.isEmpty }
    }

    /// Has the innermost scope hold `value`.
    mutating func hold(_ value: consuming HeldValue) {
        scopes[scopes.count - 1].held.append(value)
    }

    /// Adds a temporary for a value of `type`, which the source writes at `range`, and has `compute` store the value
    /// there. `reference`, where given, is the one that will name the temporary or a part of it.
    mutating func newTemporary(
        _ type: consuming RayoType,
        at range: consuming SourceLocation,
        namedBy reference: consuming LocalID? = nil,
        compute: (inout FunctionLowering, consuming Destination) -> Void,
    ) -> LocalID {
        let temporary = builder.newTemporary(type, namedBy: reference)
        compute(&self, Destination(Place(root: .local(temporary)), at: range))
        return temporary
    }

    /// Keeps each subject that a scope holds in use here without reading it, since names for its parts may be borrowed
    /// for change.
    mutating func keepSubjectsInUse() {
        for subject in scopes.flatMap(\.held).map(\.subject) {
            builder.emit(.keepInUse(subject))
        }
    }

    /// Reads `place`, the subject of a match or a loop, and drops what it reads. The subject must then hold a value,
    /// and a borrow of it lasts until here.
    mutating func keepAlive(_ place: consuming Place, at range: consuming SourceLocation) {
        builder.emit(.operand(.read(consume place, at: range)), into: nil, range: range)
    }

    /// Ends what every scope but the first `count` holds, the last held first, where a path leaves those scopes.
    mutating func endHeldValues(downTo count: consuming Int) {
        for held in scopes.dropFirst(count).reversed().flatMap({ $0.held.reversed() }) {
            switch held {
            // A place is borrowed until here, and the borrows of its parts have ended by then.
            case .place(let place, let range):
                keepAlive(place, at: range)
            case .remaining(let elements, let range):
                builder.emit(.drop(elements, at: range))
            }
        }
    }
}
