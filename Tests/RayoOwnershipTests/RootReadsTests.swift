import RayoCheckedModule
import RayoIR
@testable import RayoOwnership
import Testing

/// The step to a value at `position` in the payload of the case `one` or `two` of an enum.
private func payload(_ name: String, _ position: Int) -> PlaceStep {
    .payload(EnumCaseID(index: name == "one" ? 0 : 1, name: name), position)
}

/// The place that `steps` lead to in a local.
private func place(_ steps: [PlaceStep]) -> Place {
    Place(root: .local(LocalID(index: 0)), steps: steps)
}

struct `A later read of a part of a local` {
    @Test(arguments: [
        // A read of a value reaches a store to it, to a part of it, and to what it lies in.
        ([.field(1)], [.field(1)]),
        ([.field(1)], [.field(1), .field(0)]),
        ([.field(1), .field(0)], [.field(1)]),
        // An index that a local holds may be any element's.
        ([.elementAt(LocalID(index: 1))], [.element(0)]),
        ([.element(0)], [.elementAt(LocalID(index: 1))]),
        ([.elementAt(LocalID(index: 1))], [.elementAt(LocalID(index: 2))]),
        ([.elementAt(LocalID(index: 1)), .field(1)], [.element(0), .field(1), .field(2)]),
        // The payloads of two cases share their bytes, whatever parts of them the places are.
        ([payload("two", 1)], [payload("one", 0)]),
        ([payload("one", 0), .field(0)], [payload("two", 3), .field(1)]),
    ] as [([PlaceStep], [PlaceStep])])
    func `reaches a store that may share memory with it`(read: [PlaceStep], stored: [PlaceStep]) {
        var reads = RootReads.none
        reads.addRead(of: place(read))
        #expect(reads.reach(place(stored)))
    }

    @Test(arguments: [
        ([.field(1)], [.field(2)]),
        ([.field(1), .field(0)], [.field(1), .field(2)]),
        ([.element(0)], [.element(1)]),
        ([.elementAt(LocalID(index: 1)), .field(1)], [.element(0), .field(2)]),
        ([.element(0), .field(1)], [.elementAt(LocalID(index: 1)), .field(2)]),
        ([payload("one", 0)], [payload("one", 1)]),
        ([payload("one", 0)], [.discriminant]),
    ] as [([PlaceStep], [PlaceStep])])
    func `doesn't reach a store beside it`(read: [PlaceStep], stored: [PlaceStep]) {
        var reads = RootReads.none
        reads.addRead(of: place(read))
        #expect(!reads.reach(place(stored)))
    }
}
