import RayoCheckedModule
import RayoIR

/// The accesses live at a point that a use there may conflict with, by the root of each place they reach. Only accesses
/// from one root conflict, so a use looks at those from its own, however many others are live.
///
/// An access that only finds a place conflicts with no use, and what a pointer leads to isn't tracked, so neither is
/// listed.
struct LiveAccessesByRoot {
    /// One list that an access is in while it is live.
    private struct Listing {
        let list: Int
        /// Where the access lies in the list, or nil while it isn't live.
        var position: Int?
    }

    /// Every live access, those in no list included.
    private var live: AccessSet
    /// The live accesses in each list, in no order. Each root has two lists, which `list(of:isModifying:)` finds.
    private var lists: [[AccessID]]
    /// The lists of each access, one access after another.
    private var listings: [Listing] = []
    /// Where the lists of each access begin in `listings`, indexed by `AccessID`, and then where the last ones end.
    private var listingStarts: [Int] = [0]

    /// No live access, in a body with `localCount` locals whose accesses `accesses` describes.
    init(localCount: borrowing Int, accesses: borrowing BodyAccesses) {
        live = AccessSet(count: accesses.capacity)
        lists = Array(repeating: [], count: localCount * Self.listsPerLocal)

        // Find the lists of each access once, since it may start and stop being live on many paths. Most accesses are
        // in one.
        listings.reserveCapacity(accesses.capacity)
        listingStarts.reserveCapacity(accesses.capacity + 1)
        for index in 0..<accesses.capacity {
            if let access = accesses[AccessID(index: index)], access.kind != .locate {
                addListings(of: access, in: accesses)
            }
            listingStarts.append(listings.count)
        }
    }

    /// Adds a listing for each root of the places that `access` reaches, the last access of `accesses` so far.
    private mutating func addListings(of access: borrowing Access, in accesses: borrowing BodyAccesses) {
        let isModifying = access.kind == .modify
        let start = listings.count
        accesses.forEachReached(by: access.place, at: access.range) { reached in
            // Two places from one root need only one listing.
            guard let list = Self.list(of: reached.place.root, isModifying: isModifying),
                  !listings[start...].contains(where: { $0.list == list }) else {
                return
            }
            listings.append(Listing(list: list))
        }
    }

    /// How many lists a local has: two for its own places, and two for those in what it names.
    private static var listsPerLocal: Int { 4 }

    /// The list of the accesses that reach a place from `root` and may change it, or only read it, as `isModifying`
    /// says, or nil for what a pointer leads to.
    private static func list(of root: borrowing PlaceRoot, isModifying: consuming Bool) -> Int? {
        let kind = isModifying ? 0 : 1
        return switch copy root {
        case .local(let local):
            local.index * listsPerLocal + kind
        case .referent(let reference):
            reference.index * listsPerLocal + 2 + kind
        case .pointee:
            nil
        }
    }

    /// The live accesses that may change a place from `root`, in the order of their numbers.
    func modifying(from root: borrowing PlaceRoot) -> [AccessID] {
        guard let list = Self.list(of: root, isModifying: true) else {
            return []
        }
        return Self.inOrder(lists[list])
    }

    /// The live accesses that may change or read a place from `root`, in the order of their numbers.
    func all(from root: borrowing PlaceRoot) -> [AccessID] {
        // Find the two lists of the root.
        guard let modifying = Self.list(of: root, isModifying: true),
              let reading = Self.list(of: root, isModifying: false) else {
            return []
        }

        // Most roots have live accesses of one kind at most.
        return Self.inOrder(lists[modifying].isEmpty ? lists[reading] : lists[modifying] + lists[reading])
    }

    /// `accesses` in the order of their numbers.
    private static func inOrder(_ accesses: consuming [AccessID]) -> [AccessID] {
        accesses.count > 1 ? accesses.sorted() : accesses
    }

    /// Moves to a point where the accesses that `newLive` holds are live.
    mutating func move(to newLive: borrowing AccessSet) {
        for access in live.ids(differingFrom: newLive) {
            toggleListings(of: access)
        }
        live = copy newLive
    }

    /// Adds `access`, or takes it out where it is live already.
    mutating func toggle(_ access: consuming AccessID) {
        live.toggle(access)
        toggleListings(of: access)
    }

    /// Adds `access` to its lists, or takes it out where it is in them already.
    private mutating func toggleListings(of access: consuming AccessID) {
        for listing in listingStarts[access.index]..<listingStarts[access.index + 1] {
            // Add it at the end of a list that it isn't in.
            let list = listings[listing].list
            guard let position = listings[listing].position else {
                listings[listing].position = lists[list].count
                lists[list].append(copy access)
                continue
            }

            // Otherwise fill the gap it leaves with the last access of the list, which may be this one.
            listings[listing].position = nil
            let last = lists[list].removeLast()
            if last != access {
                lists[list][position] = last
                setPosition(of: last, in: list, to: position)
            }
        }
    }

    /// Notes that `access`, a live one, lies at `position` in `list`.
    private mutating func setPosition(
        of access: consuming AccessID,
        in list: consuming Int,
        to position: consuming Int,
    ) {
        for listing in listingStarts[access.index]..<listingStarts[access.index + 1]
        where listings[listing].list == list {
            listings[listing].position = position
        }
    }
}
