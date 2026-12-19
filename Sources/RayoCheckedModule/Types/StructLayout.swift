/// The size, alignment, and field positions of a struct or enum.
public struct StructLayout: Hashable, Sendable {
    public var layout: Layout
    /// Field indices in memory order. Enum fields at the same address keep their declaration order.
    public var layoutOrder: [Int]
    /// Byte offsets indexed by declaration order. An enum's tag is field zero.
    public var fieldOffsets: [Int]
    /// Extra bytes at the end that keep consecutive values aligned in an array.
    public var endPadding: Int

    /// All cases share the same space after the tag. Each case arranges its fields like a struct.
    init?(fields: borrowing [Layout], cases: borrowing [EnumCase]) {
        let alignment = fields.lazy.map(\.alignment).max() ?? 1
        guard let tag = fields.first, let payloadStart = Self.aligned(tag.size, to: alignment) else { return nil }

        var offsets = Array(repeating: 0, count: fields.count)
        var end = payloadStart
        for item in copy cases where !item.fields.isEmpty {
            guard let payload = StructLayout(fields: Array(fields[item.fields])) else { return nil }
            let (payloadEnd, overflow) = payloadStart.addingReportingOverflow(payload.layout.size)
            guard !overflow else { return nil }

            end = max(end, payloadEnd)
            for (field, offset) in zip(item.fields, payload.fieldOffsets) {
                offsets[field] = payloadStart + offset
            }
        }

        let order = offsets.indices.sorted { offsets[$0] < offsets[$1] }
        self.init(order: consume order, offsets: consume offsets, end: end, alignment: alignment)
    }

    /// Place the fields with the strictest alignment first so no gaps are needed between fields.
    init?(fields: borrowing [Layout]) {
        let order = fields.indices.sorted { fields[$0].alignment > fields[$1].alignment }
        var offsets = Array(repeating: 0, count: fields.count)
        var end = 0
        for field in order {
            precondition(end.isMultiple(of: fields[field].alignment))
            offsets[field] = end
            let (next, overflow) = end.addingReportingOverflow(fields[field].size)
            guard !overflow else { return nil }
            end = next
        }

        let alignment = order.first.map { fields[$0].alignment } ?? 1
        self.init(order: consume order, offsets: consume offsets, end: end, alignment: alignment)
    }

    /// Pad the value to its alignment, failing if its size exceeds what an Int can hold.
    private init?(order: consuming [Int], offsets: consuming [Int], end: borrowing Int, alignment: borrowing Int) {
        guard let size = Self.aligned(end, to: alignment) else { return nil }
        layout = Layout(size: size, alignment: copy alignment)
        layoutOrder = consume order
        fieldOffsets = consume offsets
        endPadding = size - end
    }

    /// Returns the first aligned byte at or after the given offset.
    private static func aligned(_ offset: borrowing Int, to alignment: borrowing Int) -> Int? {
        let remainder = offset % alignment
        let padding = remainder == 0 ? 0 : alignment - remainder
        let (result, overflow) = offset.addingReportingOverflow(padding)
        return overflow ? nil : result
    }
}
