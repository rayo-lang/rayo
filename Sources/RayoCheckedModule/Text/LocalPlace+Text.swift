extension LocalPlace: CustomStringConvertible {
    /// The local, then the steps to the part, such as `%0.1[2]`, where `[_]` is any element.
    public var description: String {
        "%\(local.index)" + steps.map { step in
            switch step {
            case .field(let index):
                ".\(index)"
            case .element(let index):
                "[\(index.map { String($0) } ?? "_")]"
            }
        }.joined()
    }
}
