import LLVM
import RayoCheckedProgram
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

    init(_ table: TypeTable, in context: borrowing Context) {
        self.table = table
        int8 = context.integerType(I8.self)
        void = context.voidType
        maker = context.typeMaker
    }

    /// How LLVM holds a value of `scalar`.
    func format(of scalar: ScalarType) -> NumberFormat {
        NumberFormat(of: scalar, with: maker)
    }

    /// How LLVM holds an index into an array, or a count of its elements, each of which is a UInt.
    var indexFormat: NumberFormat {
        format(of: .uint)
    }

    /// The LLVM type that holds a value of `type`, or that a function returns when it returns nothing.
    func llvmType(_ type: RayoType) -> AnyType {
        switch type {
        case .scalar(let scalar): format(of: scalar).type.anyType
        case .void: void
        case .named(.structure): llvmStruct(type).anyType
        // An LLVM array's elements lie end to end, as each element type's size apart, which is its layout's size.
        case .array(let count, let element): maker.arrayType(of: llvmType(element), count: count)
        // A pointer is one address, whatever it points to.
        case .pointer: maker.pointerType
        }
    }

    /// The LLVM type that holds a value of `type`, which must be a struct. The first ask makes it.
    func llvmStruct(_ type: RayoType) -> LLVM.StructType {
        // A struct whose type was made already keeps it.
        if let made = structs.made[type] { return made }

        let made = maker.makeStructType(named: type.description)
        made.setFields(elements(of: type), packed: true)
        structs.made[type] = made
        return made
    }

    /// The alignment, in bytes, that a value of `type`, which isn't Void, has in memory.
    func alignment(of type: RayoType) -> Int {
        table.layout(of: type).alignment
    }

    /// How a value of `type`, which isn't Void, lies in memory.
    func layout(of type: RayoType) -> Layout {
        table.layout(of: type)
    }

    /// The scalars a value of `type` splits into: an integer or a Bool is one, a struct is its fields' scalars in the
    /// order it declares the fields, an array its elements' in order, and Void is none. An array of many elements
    /// splits into many scalars, so a caller that only needs to know how many asks `scalarCount(of:)`.
    func scalars(of type: RayoType) -> [Scalar] {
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
    private func scalars(ofArrayOf count: Int, _ element: RayoType) -> [Scalar] {
        // An element with no scalars leaves none to list, however many elements there are, so they aren't walked.
        let elementScalars = scalars(of: element)
        guard !elementScalars.isEmpty else { return [] }

        return (0..<count).flatMap { index in
            elementScalars.map { Scalar(steps: [.element(index)] + $0.steps, type: $0.type) }
        }
    }

    /// How many scalars a value of `type` splits into, or `Int.max` where that many or more. It takes as long for an
    /// array of any count, since it counts an element's scalars once.
    func scalarCount(of type: RayoType) -> Int {
        switch type {
        case .scalar, .pointer: 1
        case .void: 0
        case .named(.structure(let id)):
            // Overlapping payloads must travel in a slot. Splitting them would read inactive cases.
            if id.kind == .enumeration(hasPayload: true) { Int.max }
            else { table.fields(of: type).reduce(0) { $0.addingSaturated(scalarCount(of: $1.type)) } }
        case .array(let count, let element): count.multipliedSaturated(by: scalarCount(of: element))
        }
    }

    /// The type of each field of `type`, which must be a struct, in the order the struct declares them, and the
    /// index of the element of the struct's LLVM type that holds it.
    func fields(of type: RayoType) -> [(type: RayoType, element: Int)] {
        // The elements hold the fields in the order they lie in memory, so each field's element is its place there.
        let fields = table.fields(of: type)
        if case .named(.structure(let id)) = type, case .enumeration = id.kind {
            let offsets = table.structLayout(of: type).fieldOffsets
            let indices = Dictionary(uniqueKeysWithValues: Set(offsets).sorted().enumerated().map { ($1, $0) })
            return zip(fields, offsets).map { ($0.type, indices[$1]!) }
        }
        var elements = Array(repeating: 0, count: fields.count)
        for (element, field) in table.structLayout(of: type).layoutOrder.enumerated() {
            elements[field] = element
        }
        return zip(fields, elements).map { ($0.type, $1) }
    }

    /// The elements of the LLVM type of `type`, a struct: its fields in the order they lie in memory, then the bytes
    /// that pad its end, if any. The struct is packed, so LLVM puts no padding between them, and each field lies at
    /// the table's offset.
    private func elements(of type: RayoType) -> [any TypeHandle] {
        let layout = table.structLayout(of: type)
        if case .named(.structure(let id)) = type, case .enumeration = id.kind {
            // One byte range per distinct field address lets different cases share the same storage.
            let offsets = Set(layout.fieldOffsets).sorted() + [layout.layout.size]
            return zip(offsets, offsets.dropFirst()).map { maker.arrayType(of: int8, count: $1 - $0) }
        }
        let fields = table.fields(of: type)
        var elements: [any TypeHandle] = layout.layoutOrder.map { llvmType(fields[$0].type) }

        // The bytes that pad the end, if there are any, hold nothing.
        if layout.endPadding > 0 { elements.append(maker.arrayType(of: int8, count: layout.endPadding)) }
        return elements
    }
}

private extension Int {
    /// The sum of this and `other`, both at least 0, or `Int.max` where the sum is that or more.
    func addingSaturated(_ other: Int) -> Int {
        let (sum, overflowed) = addingReportingOverflow(other)
        return overflowed ? .max : sum
    }

    /// The product of this and `other`, both at least 0, or `Int.max` where the product is that or more.
    func multipliedSaturated(by other: Int) -> Int {
        let (product, overflowed) = multipliedReportingOverflow(by: other)
        return overflowed ? .max : product
    }
}

/// The LLVM struct types an `LLVMTypes` has made, shared by its copies so that each struct gets one.
private final class StructTypes {
    var made: [RayoType: LLVM.StructType] = [:]
}
