import RayoCheckedModule
import RayoSource

/// Destroys what a place holds as the life of its value ends, which runs the `deinit`s of the value and of what it
/// holds.
public struct Destruction: Equatable, Sendable {
    /// How much of what the place holds is destroyed.
    public enum Extent: Equatable, Sendable {
        /// The value: its own `deinit` runs, and then its parts are destroyed.
        case value
        /// Its parts alone, last declared first, as the `deinit` that is running leaves them.
        case parts
    }

    /// When there is something to destroy.
    public enum Condition: Equatable, Sendable {
        /// Wherever the place holds a value, or a part of one, which the ownership stage works out. Lowering writes
        /// every destruction so.
        case held
        /// On every path. The place holds its whole value.
        case always
        /// Where the flag, a Bool local, is true as the program runs. The place then holds its whole value.
        case flagged(LocalID)
    }

    /// An enum that holds a case.
    public struct HeldCase: Equatable, Sendable {
        public let place: Place
        public let variant: EnumCaseID

        public init(_ variant: consuming EnumCaseID, in place: consuming Place) {
            self.place = place
            self.variant = variant
        }
    }

    public var place: Place
    public var extent: Extent
    /// The cases that enums must hold for `place`, which lies in their payloads, to be there at all, the outermost
    /// enum first. The program tests the tag of each as it runs, and `condition` holds only where they all match. Empty
    /// where every path has settled the cases already.
    public var cases: [HeldCase]
    public var condition: Condition
    /// Where the source declares what holds the value, or writes the value where nothing names it.
    public let range: SourceLocation

    public init(
        of place: consuming Place,
        extent: consuming Extent = .value,
        inside cases: consuming [HeldCase] = [],
        when condition: consuming Condition = .held,
        at range: consuming SourceLocation,
    ) {
        self.place = place
        self.extent = extent
        self.cases = cases
        self.condition = condition
        self.range = range
    }
}
