import RayoCheckedModule

/// The elements that a loop has yet to take from an array it owns: those from the index its counter holds on. A pass
/// takes the element at the counter and moves the counter past it in one step, so the array holds these elements, and
/// no others, wherever the loop is left.
public struct RemainingElements: Equatable, Sendable {
    /// The local that holds the array.
    public let array: LocalID
    /// The UInt local that holds the index of the first element left, or the array's count where none is.
    public let counter: LocalID

    public init(in array: consuming LocalID, from counter: consuming LocalID) {
        self.array = array
        self.counter = counter
    }

    /// The whole array, whose value is the elements left.
    var holder: Place {
        Place(root: .local(array))
    }

    /// The first element left, which the next pass takes.
    public var next: Place {
        Place(root: .local(array), steps: [.elementAt(counter)])
    }
}
