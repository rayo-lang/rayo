import LLVM
import RayoCheckedModule
import RayoIR

/// The LLVM types of a program's values, and of a function's result, laid out as the program's type table says.
struct LLVMTypes {
    /// The most scalars a small value splits into.
    static let smallValueScalarLimit = 2

    /// The program's structs, which the types follow.
    let table: TypeTable
    private let int8: IntegerType<I8>
    private let void: AnyType
    /// Makes each struct's LLVM type when it is first needed.
    private let maker: TypeMaker
    /// What was worked out for each struct so far, which every copy of these types shares.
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

    /// The scalars a small value of `type` splits into, at most `smallValueScalarLimit`: an integer, a Bool or a
    /// pointer is one, a struct is its fields' scalars in the order it declares the fields, an array its elements' in
    /// order, and Void is none. Nil where the value is large, and so travels in memory.
    func smallValueScalars(of type: consuming RayoType) -> [Scalar]? {
        switch type {
        // An integer, a Bool or a pointer is a scalar of its own.
        case .scalar, .pointer:
            [Scalar(steps: [], type: type)]
        // Void holds nothing.
        case .void:
            []
        case .named(.structure(let id)):
            smallValueScalars(ofStruct: id, type)
        case .array(let count, let element):
            smallValueScalars(ofArrayOf: count, element)
        }
    }

    /// The scalars of a small value of `type`, the struct `id`, or nil where the value is large. The first ask works
    /// them out.
    private func smallValueScalars(ofStruct id: borrowing StructID, _ type: consuming RayoType) -> [Scalar]? {
        // A struct split already keeps its answer.
        if let known = structs.smallValueScalars[copy type] {
            return known
        }

        // Overlapping payloads travel in memory, since splitting them would read the cases the value isn't.
        let scalars: [Scalar]? = if id.kind == .enumeration(hasPayload: true) {
            nil
        } else {
            smallValueScalars(ofFields: table.fields(of: type))
        }

        // Keep the answer for the next ask.
        structs.smallValueScalars.updateValue(scalars, forKey: type)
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
    private func smallValueScalars(ofArrayOf count: borrowing Int, _ element: consuming RayoType) -> [Scalar]? {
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
        guard count <= Self.smallValueScalarLimit / elementScalars.count else {
            return nil
        }
        return (0..<count).flatMap { index in
            elementScalars.map { Scalar(steps: [.element(index)] + $0.steps, type: $0.type) }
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

/// Each field selects an LLVM element. Cases can share an element when their fields start at the same byte.
private struct FieldMap {
    let fields: [(type: RayoType, element: Int)]
    let starts: [Int]
}

/// Copies of LLVMTypes share the same LLVM types, field mappings and scalars.
private final class StructTypes {
    var fieldMaps: [RayoType: FieldMap] = [:]
    var made: [RayoType: LLVM.StructType] = [:]
    /// The scalars of each struct that is small, and nil for each that is large.
    var smallValueScalars: [RayoType: [Scalar]?] = [:]
}
