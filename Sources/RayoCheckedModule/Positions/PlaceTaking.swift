/// What a position does with a place that the source writes there bare: the use it makes of the place, and the error
/// it reports where the source must write a mark before the place.
public struct PlaceTaking: Equatable {
    /// What the position does with the place, or nil where it refuses it. Where the error leaves the body without a
    /// meaning, the use lets checking go on, and no later stage sees it.
    public var use: PlaceUse?
    public var error: PlaceError?

    public init(use: consuming PlaceUse?, error: consuming PlaceError? = nil) {
        self.use = use
        self.error = error
    }
}
