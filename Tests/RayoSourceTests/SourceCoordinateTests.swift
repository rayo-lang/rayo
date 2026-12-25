import RayoSource
import Testing

struct SourceCoordinateTests {
    @Test func `positions are equal only where their lines, columns and offsets are`() {
        let position = SourceCoordinate(line: 3, column: 5, offset: 27)
        #expect(position == SourceCoordinate(line: 3, column: 5, offset: 27))
        #expect(position != SourceCoordinate(line: 4, column: 5, offset: 27))
        #expect(position != SourceCoordinate(line: 3, column: 6, offset: 27))
        #expect(position != SourceCoordinate(line: 3, column: 5, offset: 28))
    }

    @Test func `positions come in the order of their lines, then of their columns`() {
        let positions = [
            SourceCoordinate(line: 2, column: 1, offset: 20),
            SourceCoordinate(line: 1, column: 9, offset: 8),
            SourceCoordinate(line: 2, column: 4, offset: 23),
            SourceCoordinate(line: 1, column: 2, offset: 1),
        ]
        #expect(positions.sorted().map(\.description) == ["1:2", "1:9", "2:1", "2:4"])
    }

    @Test(arguments: [
        SourceCoordinate(line: 4, column: 5, offset: 27),
        SourceCoordinate(line: 3, column: 6, offset: 27),
        SourceCoordinate(line: 3, column: 5, offset: 28),
    ])
    func `of two positions that aren't equal, one comes first`(second: SourceCoordinate) {
        let first = SourceCoordinate(line: 3, column: 5, offset: 27)
        #expect(first < second)
        #expect(!(second < first))
    }
}
