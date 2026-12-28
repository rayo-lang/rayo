import RayoIR
@testable import RayoOwnership
import Testing

struct PartMapTests {
    /// The steps to the field `outer`, and to the field `inner` inside it where given.
    private func steps(_ outer: Int, _ inner: Int? = nil) -> [PlaceStep] {
        [.field(outer)] + (inner.map { [.field($0)] } ?? [])
    }

    /// A map that holds each number below `count` for the field of that index.
    private func fields(_ count: Int) -> PartMap<Int> {
        var map = PartMap<Int>()
        for index in 0..<count {
            map[steps(index)] = index
        }
        return map
    }

    @Test func `a map holds what each part was last given, and a change to a copy leaves the original as it was`() {
        let original = fields(1000)
        var copy = original
        copy[steps(700)] = -1
        copy[steps(700, 2)] = 5

        #expect((0..<1000).map { original[steps($0)] } == (0..<1000).map(\.self))
        #expect(original[steps(700, 2)] == nil && original[steps(1000)] == nil)
        #expect(copy[steps(700)] == -1 && copy[steps(700, 2)] == 5 && copy[steps(699)] == 699)
    }

    @Test func `maps are equal where they hold the same for the same parts, whatever the order it came in`() {
        var backward = PartMap<Int>()
        for index in (0..<1000).reversed() {
            backward[steps(index)] = index
        }
        var changed = backward
        changed[steps(3)] = -1

        #expect(backward == fields(1000))
        #expect(changed != backward)
        #expect(fields(999) != backward)
        changed[steps(3)] = 3
        #expect(changed == backward)
    }

    @Test func `forgetting a part forgets those inside it, and leaves those beside it and around it`() {
        var map = PartMap<Int>()
        for (place, value) in [
            (steps(1), 1), (steps(2), 2), (steps(2, 0), 20), (steps(2, 7), 27), (steps(3), 3), (steps(3, 0), 30),
        ] {
            map[place] = value
        }

        var withoutPart = map
        withoutPart.removeParts(from: steps(2))
        #expect(withoutPart.parts(inside: []).map(\.value) == [1, 3, 30])

        var withoutInner = map
        withoutInner.removeParts(from: steps(3, 0))
        #expect(withoutInner.parts(inside: []).map(\.value) == [1, 2, 20, 27, 3])

        // The map holds nothing at or inside this one.
        var same = map
        same.removeParts(from: steps(1, 4))
        #expect(same == map)
    }

    @Test func `the parts inside a place come in the order of their steps, without the place itself`() {
        var map = PartMap<Int>()
        for (place, value) in [(steps(2, 7), 27), (steps(3), 3), (steps(2), 2), (steps(2, 0), 20), (steps(1), 1)] {
            map[place] = value
        }

        #expect(map.parts(inside: steps(2)).map(\.value) == [20, 27])
        #expect(map.firstPart(inside: steps(2))?.steps == steps(2, 0))
        #expect(map.firstPart(inside: steps(1)) == nil && map.firstPart(inside: steps(9)) == nil)
        #expect(map.firstPart(inside: [])?.value == 1)
    }

    @Test func `a merge combines what both hold, and what only one does as that side's rule says`() {
        var first = PartMap<Int>()
        var second = PartMap<Int>()
        for index in 0..<100 {
            if index % 2 == 0 {
                first[steps(index)] = index
            }
            if index % 3 == 0 {
                second[steps(index)] = index + 500
            }
        }

        let merged = first.merged(
            with: second,
            both: { $0 + $1 },
            onlyInFirst: { steps, value in value + 1000 },
            onlyInSecond: { steps, value in value + 2000 },
        )
        let expected = (0..<100).map { index -> Int? in
            switch (index % 2 == 0, index % 3 == 0) {
            case (true, true):
                index * 2 + 500
            case (true, false):
                index + 1000
            case (false, true):
                index + 2500
            case (false, false):
                nil
            }
        }
        #expect((0..<100).map { merged[steps($0)] } == expected)
    }

    @Test func `a merge goes only through what differs between the two, however many parts they hold`() {
        // Change one part on each side of a map that the two share.
        let shared = fields(100_000)
        var first = shared
        var second = shared
        first[steps(12)] = -1
        second.removeParts(from: steps(70_000))

        // Count the parts that the merge looks at. The path to a part is a few dozen parts long.
        var looked = 0
        let merged = first.merged(
            with: second,
            both: {
                looked += 1
                return min($0, $1)
            },
            onlyInFirst: { _, value in
                looked += 1
                return value
            },
            onlyInSecond: { _, value in
                looked += 1
                return value
            },
        )
        #expect(looked < 1000)
        #expect(merged[steps(12)] == -1 && merged[steps(70_000)] == 70_000 && merged[steps(5)] == 5)
        #expect(merged == first)
    }

    @Test func `a merge keeps the parts that only one side holds where no rule is given for them`() {
        // Change one part on each side of a map that the two share.
        let shared = fields(100_000)
        var first = shared
        var second = shared
        first[steps(12)] = -1
        first[steps(12, 3)] = 5
        second[steps(70_000, 1)] = 6

        // Count the values that the merge combines. The path to a part is a few dozen parts long.
        var combined = 0
        let merged = first.merged(with: second) {
            combined += 1
            return min($0, $1)
        }
        #expect(combined < 1000)
        #expect(merged[steps(12)] == -1 && merged[steps(12, 3)] == 5 && merged[steps(70_000, 1)] == 6)
        #expect(merged.parts(inside: []).count == 100_002)

        // A side that holds nothing takes the other as it is.
        #expect(PartMap().merged(with: merged) { _, _ in -7 } == merged)
        #expect(merged.merged(with: PartMap()) { _, _ in -7 } == merged)
    }

    @Test func `the steps that lead on from a place come one after another, however many parts each leads to`() {
        var map = PartMap<Int>()
        for place in [steps(1), steps(2), steps(2, 4), steps(2, 7), [.field(2), .field(7), .field(0)], steps(3, 5)] {
            map[place] = 0
        }

        #expect(map.step(leadingOnFrom: [], after: nil) == .field(1))
        #expect(map.step(leadingOnFrom: [], after: .field(2)) == .field(3))
        #expect(map.step(leadingOnFrom: [], after: .field(3)) == nil)
        #expect(map.step(leadingOnFrom: steps(2), after: nil) == .field(4))
        #expect(map.step(leadingOnFrom: steps(2), after: .field(5)) == .field(7))
        #expect(map.step(leadingOnFrom: steps(2), after: .field(7)) == nil)
        #expect(map.step(leadingOnFrom: steps(1), after: nil) == nil)
    }
}
