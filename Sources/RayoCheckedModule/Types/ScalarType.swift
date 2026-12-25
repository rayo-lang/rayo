/// A type whose value is one number or truth value, which no part of a program splits: one of the prelude's integer
/// and floating-point types, or Bool. It holds the type's name and what its values are, which give everything else
/// about it.
public struct ScalarType: Hashable, Sendable, CustomStringConvertible {
    /// What a scalar type's values are.
    public enum Kind: Hashable, Sendable {
        /// Integers of `width` bits, in two's complement where they are signed.
        case integer(width: Int, isSigned: Bool)
        /// IEEE 754 binary floating-point numbers of `width` bits.
        case floatingPoint(width: Int)
        /// `true` and `false`.
        case bool
    }

    /// The name the prelude declares the type under. Two types may have values of one kind, as `Int` and `Int64`
    /// do, and still be distinct, so the name tells them apart.
    public let name: String
    public let kind: Kind
    /// The other name the program wrote for the type, such as `CInt` for Int32, which errors call it by. It is no
    /// part of the type, so a type and its alias are equal. It is one of a closed set of names, kept as a case
    /// rather than as text, so the alias adds a byte to every type the checker carries.
    public let alias: CIntegerAlias?

    /// The scalar type called `name` whose values are of `kind`. The prelude's types are the statics below.
    private init(name: String, kind: Kind, alias: CIntegerAlias? = nil) {
        self.name = name
        self.kind = kind
        self.alias = alias
    }

    /// The type, written as `alias`.
    public func aliased(as alias: CIntegerAlias) -> ScalarType {
        ScalarType(name: name, kind: kind, alias: alias)
    }

    public static func == (left: ScalarType, right: ScalarType) -> Bool {
        left.name == right.name && left.kind == right.kind
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(kind)
    }

    /// `Int`, the default integer type, which is as wide as the target's pointers: 64 bits on every target `rayoc`
    /// builds for.
    public static let int = ScalarType(name: "Int", kind: .integer(width: 64, isSigned: true))
    /// `UInt`, which is as wide as the target's pointers: 64 bits on every target `rayoc` builds for.
    public static let uint = ScalarType(name: "UInt", kind: .integer(width: 64, isSigned: false))
    public static let bool = ScalarType(name: "Bool", kind: .bool)

    public static let float = ScalarType(name: "Float", kind: .floatingPoint(width: 32))
    /// `Double`, the default floating-point type.
    public static let double = ScalarType(name: "Double", kind: .floatingPoint(width: 64))

    // The integer types of a fixed width, which a file format or a C library asks for.
    public static let int8 = ScalarType(name: "Int8", kind: .integer(width: 8, isSigned: true))
    public static let int16 = ScalarType(name: "Int16", kind: .integer(width: 16, isSigned: true))
    public static let int32 = ScalarType(name: "Int32", kind: .integer(width: 32, isSigned: true))
    public static let int64 = ScalarType(name: "Int64", kind: .integer(width: 64, isSigned: true))
    public static let uint8 = ScalarType(name: "UInt8", kind: .integer(width: 8, isSigned: false))
    public static let uint16 = ScalarType(name: "UInt16", kind: .integer(width: 16, isSigned: false))
    public static let uint32 = ScalarType(name: "UInt32", kind: .integer(width: 32, isSigned: false))
    public static let uint64 = ScalarType(name: "UInt64", kind: .integer(width: 64, isSigned: false))

    /// The integer types of a fixed width, signed then unsigned, each from the narrowest to the widest.
    private static let fixedWidthIntegers: [ScalarType] = [
        .int8, .int16, .int32, .int64, .uint8, .uint16, .uint32, .uint64,
    ]

    /// The scalar types the prelude declares, in the order it declares their built-ins.
    public static let prelude: [ScalarType] = [.int, .uint, .bool] + fixedWidthIntegers + [.float, .double]

    /// The prelude's scalar type called `name`, or nil where it has none.
    public static func named(_ name: String) -> ScalarType? {
        prelude.first { $0.name == name }
    }

    public var description: String { name }

    /// Whether the type is an integer type.
    public var isInteger: Bool {
        if case .integer = kind {
            true
        } else {
            false
        }
    }

    /// Whether the type is a floating-point type.
    public var isFloatingPoint: Bool {
        if case .floatingPoint = kind {
            true
        } else {
            false
        }
    }

    /// Whether the type is an integer or a floating-point type.
    public var isNumber: Bool {
        isInteger || isFloatingPoint
    }

    /// Whether the type's values carry a sign, as a signed integer type's and a floating-point type's do. Bool has no
    /// sign.
    public var isSigned: Bool {
        switch kind {
        case .integer(_, let isSigned):
            isSigned
        case .floatingPoint:
            true
        case .bool:
            false
        }
    }

    /// The bits a value of the type holds: a number's width, and one bit for a Bool.
    public var bitWidth: Int {
        switch kind {
        case .integer(let width, _),
            .floatingPoint(let width):
            width
        case .bool:
            1
        }
    }

    /// How a value of the type lies in memory: a number in as many bytes as its width fills, aligned to that many,
    /// and a Bool in one byte.
    public var layout: Layout {
        switch kind {
        case .integer(let width, _),
            .floatingPoint(let width):
            Layout(size: width / 8, alignment: width / 8)
        case .bool:
            Layout(size: 1, alignment: 1)
        }
    }

    /// `value`, one that the floating-point type holds, in the fewest digits that no other value of the type rounds to.
    public func text(of value: Double) -> String {
        bitWidth == 32 ? "\(Float(value))" : "\(value)"
    }

    /// The values an integer literal of the type can have, or nil where the type takes no integer literal.
    public var literalRange: ClosedRange<Int128>? {
        guard case .integer(let width, let isSigned) = kind else {
            return nil
        }
        let top = Int128(1) << (isSigned ? width - 1 : width)
        return isSigned ? -top...(top - 1) : 0...(top - 1)
    }

    /// Whether the type is as wide as the target's pointers, as `Int` and `UInt` are, rather than of a fixed width.
    private var hasPointerWidth: Bool {
        self == .int || self == .uint
    }

    /// Whether a value of this type converts implicitly to `target`: both are of a fixed width, and `target` holds
    /// every value of this type. `Int` and `UInt` take no part, since their width changes with the target.
    public func widens(to target: ScalarType) -> Bool {
        !hasPointerWidth && !target.hasPointerWidth && target.holdsEveryValue(of: self)
    }

    /// Whether this type holds every value of `source`: both are integer types, this one is wider, and it is signed
    /// wherever `source` is.
    public func holdsEveryValue(of source: ScalarType) -> Bool {
        guard case .integer(let width, let isSigned) = kind,
              case .integer(let sourceWidth, let sourceIsSigned) = source.kind
        else {
            return false
        }
        return width > sourceWidth && (isSigned || !sourceIsSigned)
    }

    /// Whether `T(_: U)`, with `T` this type and `U` `source`, converts a value of `source` to this type. Each number
    /// type converts from every number type, its own among them, and Bool from none.
    public func converts(from source: ScalarType) -> Bool {
        isNumber && source.isNumber
    }
}
