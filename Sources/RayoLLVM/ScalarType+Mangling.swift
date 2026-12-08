import RayoCheckedProgram

/// The letter a symbol spells each scalar type with.
extension ScalarType {
    private static let mangledCodes: [ScalarType: String] = [
        .int: "i", .uint: "u", .bool: "b",
        .int8: "c", .int16: "s", .int32: "l", .int64: "q",
        .uint8: "h", .uint16: "t", .uint32: "m", .uint64: "w",
    ]

    /// The letter a symbol spells the type with.
    var mangledCode: String {
        guard let code = Self.mangledCodes[self] else { preconditionFailure("every scalar type has a letter") }
        return code
    }

    /// The scalar type a symbol spells as `code`, or nil where none is.
    init?(mangledCode code: String) {
        guard let type = Self.mangledCodes.first(where: { $0.value == code })?.key else { return nil }
        self = type
    }
}
