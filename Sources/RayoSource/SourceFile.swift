/// The original bytes of one compiler input, identified before lexing begins.
public struct SourceFile: Sendable {
    public let id: SourceFileID
    public let bytes: [UInt8]

    public init(id: consuming SourceFileID = .compiled, bytes: consuming [UInt8]) {
        self.id = consume id
        self.bytes = consume bytes
    }

    /// Returns the original text at this location, including comments and whitespace.
    public func text(at location: borrowing SourceLocation) -> String {
        let file = location.file
        precondition(file == id, "The location must belong to this file")
        return String(decoding: bytes[location.start.offset..<location.end.offset], as: UTF8.self)
    }
}
