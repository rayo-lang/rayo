import RayoIR

/// The accesses live at a point: those that some code after it uses, before any statement begins them again.
struct LiveAccesses: DataflowState {
    private(set) var ids: NotedIDSet<AccessID>

    var direction: DataflowDirection { .backward }

    /// The state at the end of a function that numbers its accesses below `accessCount`, after which no code uses one.
    init(accessCount: borrowing Int) {
        ids = NotedIDSet(count: accessCount)
    }

    /// The accesses live where `ids` are.
    private init(_ ids: consuming NotedIDSet<AccessID>) {
        self.ids = ids
    }

    func merged(with other: borrowing LiveAccesses) -> LiveAccesses {
        LiveAccesses(ids.union(other.ids))
    }

    /// Notes which accesses come and go from here on.
    mutating func noteChanges() {
        ids.noteChanges()
    }

    mutating func apply(_ effect: consuming Effect, in function: borrowing Void) {
        switch effect {
        // A use reaches the place through the access, and a dependence needs the access live where a value comes to
        // depend on it.
        case .use(let id),
            .depend(_, let id):
            ids.insert(id)

        // Code before an access begins can't use it, whatever the code after it does.
        case .begin(let id, _):
            ids.remove(id)

        case .read,
            .move,
            .moveNext,
            .store,
            .end,
            .declare,
            .retire,
            .exit,
            .keepInUse,
            .leaveOnOtherTarget,
            .destroy,
            .displace:
            break
        }
    }
}
