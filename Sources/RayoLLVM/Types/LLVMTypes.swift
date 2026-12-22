import LLVM
import RayoCheckedModule
import RayoIR

/// The LLVM types of a program's values, and of a function's result, laid out as the program's type table says.
struct LLVMTypes {
    /// The program's structs, which the types follow.
    let table: TypeTable
    private let int8: IntegerType<I8>
    private let void: AnyType
    /// Makes each struct's LLVM type when it is first needed.
    private let maker: TypeMaker
    /// The LLVM type of each struct made so far, which every copy of these types shares.
    private let structs = StructTypes()

    init(_ table: consuming TypeTable, in context: borrowing Context) {
        self.table = table
        int8 = context.integerType(I8.self)
        void = context.voidType
        maker = context.typeMaker
    }

    /// How LLVM holds a value of `scalar`.
    func format(of scalar: borrowing ScalarType) -> NumberFormat {
        NumberFormat(of: scalar, with: maker)
    }

    /// How LLVM holds an index into an array, or a count of its elements, each of which is a UInt.
    var indexFormat: NumberFormat {
        format(of: .uint)
    }

    /// The LLVM type that holds a value of `type`, or that a function returns when it returns nothing.
    func llvmType(_ type: consuming RayoType) -> AnyType {
        switch type {
        case .scalar(let scalar):
            format(of: scalar).type.anyType
        case .void:
            void
        case .named(.structure):
            llvmStruct(type).anyType
        // An LLVM array's elements lie end to end, as each element type's size apart, which is its layout's size.
        case .array(let count, let element):
            maker.arrayType(of: llvmType(element), count: count)
        // A pointer is one address, whatever it points to.
        case .pointer:
            maker.pointerType
        }
    }

    /// The LLVM type that holds a value of `type`, which must be a struct. The first ask makes it.
    func llvmStruct(_ type: consuming RayoType) -> LLVM.StructType {
        // A struct whose type was made already keeps it.
        if let made = structs.made[copy type] {
            return made
        }

        // Make the LLVM type, and keep it for the next ask.
        let made = maker.makeStructType(named: type.description)
        made.setFields(elements(of: copy type), packed: true)
        structs.made[type] = made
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

    /// The scalars a value of `type` splits into: an integer or a Bool is one, a struct is its fields' scalars in the
    /// order it declares the fields, an array its elements' in order, and Void is none. An array of many elements
    /// splits into many scalars, so a caller that only needs to know how many asks `scalarCount(of:)`.
    func scalars(of type: consuming RayoType) -> [Scalar] {
        switch type {
        // An integer, a Bool or a pointer is a scalar of its own.
        case .scalar, .pointer:
            [Scalar(steps: [], type: type)]

        // Void holds nothing.
        case .void:
            []

        // A struct is the scalars of each field in turn, each lying inside its field.
        case .named(.structure):
            table.fields(of: type).enumerated().flatMap { index, field in
                scalars(of: field.type).map { Scalar(steps: [.field(index)] + $0.steps, type: $0.type) }
            }

        // An array is the scalars of each element in turn.
        case .array(let count, let element):
            scalars(ofArrayOf: count, element)
        }
    }

    /// The scalars of an array of `count` values of `element`: each element's in turn, each lying inside its element.
    private func scalars(ofArrayOf count: borrowing Int, _ element: consuming RayoType) -> [Scalar] {
        // An array of no elements holds nothing.
        guard count > 0 else {
            return []
        }

        // An element with no scalars leaves none to list, however many elements there are, so they aren't walked.
        let elementScalars = scalars(of: element)
        guard !elementScalars.isEmpty else {
            return []
        }

        // List the element's scalars once for each index.
        return (0..<count).flatMap { index in
            elementScalars.map { Scalar(steps: [.element(index)] + $0.steps, type: $0.type) }
        }
    }

    /// How many scalars a value of `type` splits into, or `Int.max` where that many or more. It takes as long for an
    /// array of any count, since it counts an element's scalars once.
    func scalarCount(of type: consuming RayoType) -> Int {
        switch type {
        case .scalar, .pointer:
            1
        case .void:
            0
        case .named(.structure(let id)):
            // Overlapping payloads must travel in a slot. Splitting them would read inactive cases.
            if id.kind == .enumeration(hasPayload: true) {
                Int.max
            } else {
                table.fields(of: type).reduce(0) { $0.addingSaturated(scalarCount(of: $1.type)) }
            }
        case .array(let count, let element):
            count.multipliedSaturated(by: scalarCount(of: element))
        }
    }

    /// Each field's type and LLVM element index, in declaration order.
    func fields(of type: borrowing RayoType) -> [(type: RayoType, element: Int)] {
        fieldMap(of: type).fields
    }

    /// Build the mapping once so field accesses and the LLVM type use the same element boundaries.
    private func fieldMap(of value: borrowing RayoType) -> FieldMap {
        // A struct mapped already keeps its mapping.
        let type = copy value
        if let cached = structs.fieldMaps[type] {
            return cached
        }

        // Look up the fields and where they lie.
        let fields = table.fields(of: type)
        let layout = table.structLayout(of: type)
        let isEnum = if case .named(.structure(let id)) = type, case .enumeration = id.kind {
            true
        } else {
            false
        }

        // Number the elements in layout order, with one for all of an enum's fields that start at the same byte.
        var indices = Array(repeating: 0, count: fields.count)
        var starts: [Int] = []
        for field in layout.layoutOrder {
            let offset = layout.fieldOffsets[field]
            if !isEnum || starts.last != offset {
                starts.append(offset)
            }
            indices[field] = starts.count - 1
        }

        // Keep the mapping for the next ask.
        let mapping = FieldMap(fields: zip(fields, indices).map { ($0.type, $1) }, starts: consume starts)
        structs.fieldMaps[type] = mapping
        return mapping
    }

    /// LLVM packs the elements so their addresses match the offsets chosen by the type checker.
    private func elements(of type: consuming RayoType) -> [any TypeHandle] {
        // An enum's elements are bytes, one run for each offset its fields start at.
        let layout = table.structLayout(of: type)
        if case .named(.structure(let id)) = type, case .enumeration = id.kind {
            let offsets = fieldMap(of: type).starts + [layout.layout.size]
            return zip(offsets, offsets.dropFirst()).map { maker.arrayType(of: int8, count: $1 - $0) }
        }

        // A struct's elements are its fields in layout order.
        let fields = table.fields(of: type)
        var elements: [any TypeHandle] = layout.layoutOrder.map { llvmType(fields[$0].type) }

        // The bytes that pad the end, if there are any, hold nothing.
        if layout.endPadding > 0 {
            elements.append(maker.arrayType(of: int8, count: layout.endPadding))
        }
        return elements
    }
}

private extension Int {
    /// The sum of this and `other`, both at least 0, or `Int.max` where the sum is that or more.
    func addingSaturated(_ other: borrowing Int) -> Int {
        let (sum, overflowed) = addingReportingOverflow(other)
        return overflowed ? .max : sum
    }

    /// The product of this and `other`, both at least 0, or `Int.max` where the product is that or more.
    func multipliedSaturated(by other: borrowing Int) -> Int {
        let (product, overflowed) = multipliedReportingOverflow(by: other)
        return overflowed ? .max : product
    }
}

/// Each field selects an LLVM element. Cases can share an element when their fields start at the same byte.
private struct FieldMap {
    let fields: [(type: RayoType, element: Int)]
    let starts: [Int]
}

/// Copies of LLVMTypes share the same LLVM types and field mappings.
private final class StructTypes {
    var fieldMaps: [RayoType: FieldMap] = [:]
    var made: [RayoType: LLVM.StructType] = [:]
}
