import LLVM
import RayoCheckedModule
import RayoIR

/// The LLVM types of a program's values, and of a function's result, laid out as the program's type table says.
struct LLVMTypes {
    /// The most scalars a small value splits into.
    static let smallValueScalarLimit = 2

    /// The program's structs and enums, which the types follow.
    let table: TypeTable
    private let int8: IntegerType
    private let void: AnyType
    /// Makes the LLVM type of each struct and enum when it is first needed.
    private let maker: TypeMaker
    /// What was worked out for each struct and enum so far, which every copy of these types shares.
    private let known = KnownTypes()

    init(_ table: consuming TypeTable, in context: borrowing Context) {
        self.table = table
        void = context.voidType
        maker = context.typeMaker
        int8 = maker.integerType(bitWidth: 8)
    }

    /// How LLVM holds a value of `scalar`, an integer or a Bool.
    func format(of scalar: borrowing ScalarType) -> NumberFormat {
        NumberFormat(of: scalar, with: maker)
    }

    /// The LLVM type that holds a value of `scalar`, a floating-point type.
    func floatType(of scalar: borrowing ScalarType) -> FloatType {
        scalar.bitWidth == 32 ? maker.floatType : maker.doubleType
    }

    /// How LLVM holds an index into an array, or a count of its elements, each of which is a UInt.
    var indexFormat: NumberFormat {
        format(of: .uint)
    }

    /// The LLVM type that holds a value of `type`, or that a function returns when it returns nothing.
    func llvmType(_ type: consuming RayoType) -> AnyType {
        switch type {
        case .scalar(let scalar) where scalar.isFloatingPoint:
            floatType(of: scalar).anyType
        case .scalar(let scalar):
            format(of: scalar).type.anyType
        case .void:
            void
        case .named(.structure(let id)):
            llvmStruct(id).anyType
        case .array(let count, let element):
            llvmArray(of: count, element)
        // A pointer is one address, whatever it points to.
        case .pointer:
            maker.pointerType
        }
    }

    /// The LLVM type that holds an array of `count` values of `element`. Its elements lie end to end, as each element
    /// type's size apart, which is its layout's size.
    private func llvmArray(of count: borrowing UInt64, _ element: borrowing RayoType) -> AnyType {
        // LLVM walks each element of a value it loads whole, so elements that take no memory are left out. An
        // element's address comes from its own type and index, and needs none of them.
        let takesMemory = table.layout(of: element).size > 0
        return maker.arrayType(of: llvmType(copy element), count: takesMemory ? copy count : 0)
    }

    /// The LLVM type that holds a value of the struct or enum `id`. The first ask makes it.
    func llvmStruct(_ id: borrowing StructID) -> LLVM.StructType {
        // A type whose LLVM type was made already keeps it.
        if let made = known.made[copy id] {
            return made
        }

        // Make the LLVM type, and keep it for the next ask.
        let made = maker.makeStructType(named: id.name)
        made.setFields(elements(of: id), packed: true)
        known.made[copy id] = made
        return made
    }

    /// The alignment, in bytes, that a value of `type`, which isn't Void, has in memory.
    func alignment(of type: borrowing RayoType) -> Int {
        table.layout(of: type).alignment
    }

    /// How a value of `type`, which isn't Void, lies in memory.
    func layout(of type: borrowing RayoType) -> Layout {
        table.layout(of: type)
    }

    /// The scalars a small value of `type` splits into, at most `smallValueScalarLimit`: a number, a Bool or a
    /// pointer is one, a struct is its fields' scalars in the order it declares the fields, an enum without payloads
    /// its tag, an array its elements' in order, and Void is none. Nil where the value is large, and so travels in
    /// memory.
    func smallValueScalars(of type: consuming RayoType) -> [Scalar]? {
        switch type {
        // A number, a Bool or a pointer is a scalar of its own.
        case .scalar, .pointer:
            [Scalar(steps: [], type: type)]
        // Void holds nothing.
        case .void:
            []
        case .named(.structure(let id)):
            smallValueScalars(ofNamed: id)
        case .array(let count, let element):
            smallValueScalars(ofArrayOf: count, element)
        }
    }

    /// The scalars of a small value of the struct or enum `id`, or nil where the value is large. The first ask works
    /// them out.
    private func smallValueScalars(ofNamed id: borrowing StructID) -> [Scalar]? {
        // A type split already keeps its answer.
        if let scalars = known.smallValueScalars[copy id] {
            return scalars
        }

        // Overlapping payloads travel in memory, since splitting them would read the cases the value isn't.
        let scalars: [Scalar]? = switch table[copy id] {
        case .structure(let structure):
            smallValueScalars(ofFields: structure.fields)
        case .enumeration(let enumeration):
            enumeration.hasPayload ? nil : [Scalar(steps: [.tag], type: .scalar(enumeration.tag))]
        }

        // Keep the answer for the next ask.
        known.smallValueScalars.updateValue(scalars, forKey: copy id)
        return scalars
    }

    /// The scalars of `fields` in turn, each lying inside its field, or nil where they are more than a small value's.
    private func smallValueScalars(ofFields fields: consuming [Field]) -> [Scalar]? {
        // Gather each field's scalars in turn.
        var scalars: [Scalar] = []
        for (index, field) in fields.enumerated() {
            // Stop at the first field that takes the struct past the limit.
            guard let fieldScalars = smallValueScalars(of: field.type),
                  scalars.count + fieldScalars.count <= Self.smallValueScalarLimit else {
                return nil
            }

            // Each scalar lies inside its field.
            scalars += fieldScalars.map { Scalar(steps: [.field(index)] + $0.steps, type: $0.type) }
        }
        return scalars
    }

    /// The scalars of an array of `count` values of `element`, each element's in turn and lying inside its element, or
    /// nil where they are more than a small value's.
    private func smallValueScalars(ofArrayOf count: borrowing UInt64, _ element: consuming RayoType) -> [Scalar]? {
        // An array of no elements holds nothing, however large its element is.
        guard count > 0 else {
            return []
        }

        // An array that holds a large element is large.
        guard let elementScalars = smallValueScalars(of: element) else {
            return nil
        }

        // An element with no scalars leaves none to list, however many elements there are.
        guard !elementScalars.isEmpty else {
            return []
        }

        // List each element's scalars only where they all fit, since the count may be in the billions.
        guard count <= UInt64(Self.smallValueScalarLimit / elementScalars.count) else {
            return nil
        }
        return (0..<count).flatMap { index in
            elementScalars.map { Scalar(steps: [.element(index)] + $0.steps, type: $0.type) }
        }
    }

    /// The part that each field of the struct `id` is, in declaration order. The first ask works them out.
    func fields(of id: borrowing StructID) -> [AggregatePart] {
        // A struct asked for already keeps its answer.
        if let fields = known.fields[copy id] {
            return fields
        }

        // Lowering steps into a field only of a struct.
        guard case .structure(let structure) = table[copy id] else {
            preconditionFailure("only a struct has fields")
        }

        // The LLVM type has an element for each field, in layout order.
        var elements = Array(repeating: 0, count: structure.fields.count)
        for (element, field) in table.structLayout(of: id).layoutOrder.enumerated() {
            elements[field] = element
        }

        // Keep the answer for the next ask.
        let fields = zip(structure.fields, elements).map { AggregatePart(type: $0.type, element: $1) }
        known.fields[copy id] = fields
        return fields
    }

    /// The parts that the tag and the payloads of the enum `id` are. The first ask works them out.
    func parts(ofEnum id: borrowing StructID) -> EnumParts {
        // An enum asked for already keeps its answer.
        if let parts = known.enumParts[copy id] {
            return parts
        }

        // Lowering steps into a tag or a payload only of an enum.
        guard case .enumeration(let enumeration) = table[copy id] else {
            preconditionFailure("only an enum has a tag and payloads")
        }

        // The LLVM type has an element for each byte that a part starts at, which cases may share.
        let layout = table.enumLayout(of: id)
        let starts = Set([layout.tagOffset] + layout.payloadOffsets.joined()).sorted()
        let elements = Dictionary(uniqueKeysWithValues: zip(starts, starts.indices))
        func part(_ type: consuming RayoType, at offset: borrowing Int) -> AggregatePart {
            // Every part's offset is among the starts.
            guard let element = elements[copy offset] else {
                preconditionFailure("an enum's part starts at no element")
            }
            return AggregatePart(type: type, element: element)
        }

        // Keep the answer for the next ask.
        let payloads = zip(enumeration.cases, layout.payloadOffsets).map { item, offsets in
            zip(item.payload, offsets).map { part($0.type, at: $1) }
        }
        let tag = part(.scalar(enumeration.tag), at: layout.tagOffset)
        let parts = EnumParts(tag: consume tag, payloads: consume payloads, starts: consume starts)
        known.enumParts[copy id] = parts
        return parts
    }

    /// The elements of the LLVM type that holds a value of the struct or enum `id`. LLVM packs them, so their
    /// addresses match the offsets that the layout gives.
    private func elements(of id: borrowing StructID) -> [any TypeHandle] {
        switch table[copy id] {
        case .structure(let structure):
            elements(of: structure, laidOutAs: table.structLayout(of: id))
        // An enum's elements are bytes, one run for each offset that a part of it starts at.
        case .enumeration:
            byteRuns(from: parts(ofEnum: id).starts, upTo: table.enumLayout(of: id).layout.size)
        }
    }

    /// The elements of `structure`'s LLVM type: its fields in layout order, and the bytes that pad its end.
    private func elements(
        of structure: borrowing LaidOutStruct,
        laidOutAs layout: borrowing StructLayout,
    ) -> [any TypeHandle] {
        // Each field is an element, which holds no bytes where the field takes no memory.
        let fields = structure.fields
        var elements: [any TypeHandle] = layout.layoutOrder.map { element(holding: fields[$0].type) }

        // The bytes that pad the end, if there are any, hold nothing.
        if layout.endPadding > 0 {
            elements.append(maker.arrayType(of: int8, count: UInt64(layout.endPadding)))
        }
        return elements
    }

    /// The element of a struct's LLVM type that holds a field of `type`: the field's own LLVM type, or no bytes where
    /// the field takes no memory.
    private func element(holding type: borrowing RayoType) -> any TypeHandle {
        // LLVM walks each part of a value it loads whole, and a field that takes no memory may have any number of
        // parts. What lies in the field is reached through the field's own type, so the element needs none of them.
        guard table.layout(of: type).size > 0 else {
            return maker.arrayType(of: int8, count: 0)
        }
        return llvmType(copy type)
    }

    /// An array of bytes for each of `starts`, which reaches to the next one, or to `end` from the last.
    private func byteRuns(from starts: borrowing [Int], upTo end: consuming Int) -> [any TypeHandle] {
        // Each run ends where the next one starts.
        let bounds = copy starts + [end]
        return zip(bounds, bounds.dropFirst()).map { maker.arrayType(of: int8, count: UInt64($1 - $0)) }
    }
}

/// The checked module's record of a struct, which LLVM's own struct types share the name of.
private typealias LaidOutStruct = RayoCheckedModule.StructType

/// A part of a struct or an enum: its type, and the element of the LLVM type that it starts at.
struct AggregatePart {
    let type: RayoType
    let element: Int
}

/// The parts of an enum. Cases share an element where their payloads have values that start at the same byte.
struct EnumParts {
    let tag: AggregatePart
    /// The values of each case's payload, as the enum declares them.
    let payloads: [[AggregatePart]]
    /// The byte each element of the enum's LLVM type starts at.
    let starts: [Int]
}

/// Copies of LLVMTypes share the same LLVM types, parts and scalars.
private final class KnownTypes {
    var fields: [StructID: [AggregatePart]] = [:]
    var enumParts: [StructID: EnumParts] = [:]
    var made: [StructID: LLVM.StructType] = [:]
    /// The scalars of each struct or enum that is small, and nil for each that is large.
    var smallValueScalars: [StructID: [Scalar]?] = [:]
}
