import RayoCheckedModule

extension LocalID: PersistentKey {
    var rank: UInt64 { UInt64(0).mixed(with: UInt64(index), kind: 0) }

    func order(from other: borrowing LocalID) -> KeyOrder {
        if index == other.index {
            .same
        } else {
            index < other.index ? .before : .after
        }
    }
}
