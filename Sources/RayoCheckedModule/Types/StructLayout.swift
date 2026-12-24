/// The size, alignment, and field positions of a struct.
public struct StructLayout: Hashable, Sendable {
    public var layout: Layout
    /// Field indices in memory order.
    public var layoutOrder: [Int]
    /// Byte offsets indexed by declaration order.
    public var fieldOffsets: [Int]
    /// Extra bytes at the end that keep consecutive values aligned in an array.
    public var endPadding: Int

    /// Place the fields with the strictest alignment first so no gaps are needed between fields.
    init?(fields: borrowing [Layout]) {
        // Lay the fields end to end in that order.
        let order = fields.indices.sorted { fields[$0].alignment > fields[$1].alignment }
        var offsets = Array(repeating: 0, count: fields.count)
        var end = 0
        for field in order {
            // Each size is a multiple of its alignment, so the next field, aligned no more strictly, needs no gap.
            precondition(end.isMultiple(of: fields[field].alignment))
            offsets[field] = end

            // Fields that take more bytes than an Int can count have no layout.
            let (next, overflow) = end.addingReportingOverflow(fields[field].size)
            guard !overflow else {
                return nil
            }
            end = next
        }

        // The first field is the most aligned, and the struct is aligned as it is, so its end is padded to that.
        let alignment = order.first.map { fields[$0].alignment } ?? 1
        guard let size = Layout.aligned(end, to: alignment) else {
            return nil
        }

        // Keep where everything lies.
        layout = Layout(size: size, alignment: alignment)
        layoutOrder = consume order
        fieldOffsets = consume offsets
        endPadding = size - end
    }
}
