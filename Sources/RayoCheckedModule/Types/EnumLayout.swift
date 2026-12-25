/// The size, alignment, and positions of the tag and the payloads of an enum.
public struct EnumLayout: Hashable, Sendable {
    public let layout: Layout
    /// Where the tag lies, in bytes from the enum's start.
    public let tagOffset: Int
    /// Where each value of each case's payload lies, in bytes from the enum's start, as the enum declares them.
    public let payloadOffsets: [[Int]]

    /// Lays an enum out from the layouts of its tag and of the values that each case holds, or fails where its size
    /// doesn't fit in an Int. All cases share the space after the tag, where each arranges its values like a struct.
    init?(tag: borrowing Layout, payloads: borrowing [[Layout]]) {
        // The payloads start after the tag, aligned as the most-aligned value.
        let alignment = (copy payloads).joined().lazy.map(\.alignment).reduce(tag.alignment, max)
        guard let payloadStart = Layout.aligned(tag.size, to: alignment) else {
            return nil
        }

        // Lay each case's payload out from there, and end after the largest.
        var offsets: [[Int]] = []
        var end = payloadStart
        for values in copy payloads {
            // A payload too large for memory leaves the enum none.
            guard let payload = StructLayout(fields: values) else {
                return nil
            }

            // It must end where an Int can still count.
            let (payloadEnd, overflow) = payloadStart.addingReportingOverflow(payload.layout.size)
            guard !overflow else {
                return nil
            }
            end = max(end, payloadEnd)

            // Its values lie before that end, so their offsets fit too.
            offsets.append(payload.fieldOffsets.map { payloadStart + $0 })
        }

        // Pad the end, so that consecutive enums in an array are aligned.
        guard let size = Layout.aligned(end, to: alignment) else {
            return nil
        }
        layout = Layout(size: size, alignment: alignment)
        tagOffset = 0
        payloadOffsets = consume offsets
    }
}
