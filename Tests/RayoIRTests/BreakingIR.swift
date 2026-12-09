import RayoCheckedProgram
import RayoIR
import RayoSource
import Testing

// A verifier's test needs IR that breaks one of the IR's rules. Lowering and the ownership stage keep every rule, so
// no source gives such IR: these helpers change the IR a source lowers to, in Swift, to break the one rule a test
// checks.

extension IRProgram {
    /// The ID of the function whose qualified name is `name`, such as `main.f(_: Int)`.
    func id(of name: String) throws -> FunctionID {
        try #require(functions.ids.first { functions[$0].qualifiedName == name })
    }

    /// The body of the function whose qualified name is `name`.
    func body(of name: String) throws -> IRBody {
        try #require(bodies[try id(of: name)])
    }

    /// Changes the body of the function whose qualified name is `name` by `change`.
    mutating func changeBody(of name: String, by change: (inout IRBody) throws -> Void) throws {
        let id = try id(of: name)
        var body = try #require(bodies[id])
        try change(&body)
        bodies[id] = body
    }

    /// Changes the declaration of the function whose qualified name is `name` by `change`. Every function keeps its ID.
    mutating func changeDeclaration(of name: String, by change: (inout FunctionDeclaration) -> Void) throws {
        let changed = try id(of: name)
        let count = (functions.ids.last?.index ?? -1) + 1
        var table = FunctionTable()
        for index in 0..<count {
            let id = FunctionID(index: index)
            // A function that checking dropped keeps its ID, with no declaration under it.
            guard functions.ids.contains(id) else {
                _ = table.declareFailed()
                continue
            }
            var declaration = functions[id]
            if id == changed { change(&declaration) }
            _ = table.declare(declaration)
        }
        functions = table
    }
}

extension FunctionDeclaration {
    /// Names the function as its parameters spell it, after the name it has, as in `f(_: &Int)`.
    mutating func spellNameFromParameters() {
        name = FunctionDeclaration.name(String(name.prefix { $0 != "(" }), parameters: parameters)
    }
}

extension IRBody {
    /// Adds a temporary of `type` that no statement stores, and returns the place `steps` lead to from it. It stands
    /// for a place of a type that no source gives where the test puts it.
    mutating func placeOfNewTemporary(_ type: RayoType, steps: [PlaceStep] = []) -> Place {
        locals.append(.temporary(type))
        return Place(root: .local(LocalID(index: locals.count - 1)), steps: steps)
    }

    /// Adds a temporary of `type` that no statement stores, and returns a read of the place `steps` lead to from it.
    mutating func readOfNewTemporary(_ type: RayoType, steps: [PlaceStep] = []) -> Operand {
        .read(placeOfNewTemporary(type, steps: steps), at: nowhere)
    }

    /// The local that the source declares as `name`.
    func local(named name: String) throws -> LocalID {
        let index = try #require(locals.firstIndex { local in
            guard case .source(let localName, _, _, _) = local else { return false }
            return localName == name
        })
        return LocalID(index: index)
    }

    /// Changes the last statement of the entry block, the last that a test's source writes, by `change`, which may
    /// add locals to the body.
    mutating func changeLastStatement(by change: (inout Statement, inout IRBody) throws -> Void) throws {
        let last = blocks[0].statements.popLast()
        var statement = try #require(last)
        try change(&statement, &self)
        blocks[0].statements.append(statement)
    }

    /// Writes `statements` just after the call that is lent the access `id`, as the ownership stage writes the end of
    /// an access, and the retirement of a local, after its last use.
    mutating func insert(_ statements: [Statement], afterTheCallLent id: AccessID) throws {
        for blockIndex in blocks.indices {
            let call = blocks[blockIndex].statements.firstIndex { statement in
                guard case .compute(_, .call(_, let arguments), _) = statement else { return false }
                return arguments.contains(.access(id))
            }
            guard let call else { continue }
            blocks[blockIndex].statements.insert(contentsOf: statements, at: call + 1)
            return
        }
        throw MissingPart.call
    }

    /// Changes, by `change`, what the statement that begins the access `id` does, and to which place.
    mutating func changeAccess(_ id: AccessID, by change: (inout Access) -> Void) throws {
        for blockIndex in blocks.indices {
            for (index, statement) in blocks[blockIndex].statements.enumerated() {
                guard case .begin(id, var access) = statement else { continue }
                change(&access)
                blocks[blockIndex].statements[index] = .begin(id, access)
                return
            }
        }
        throw MissingPart.beginning(of: id)
    }
}

extension Statement {
    /// Replaces, with `operand`, the operand at `index` of the value the statement computes, in the order the value
    /// evaluates its operands. A call's operand is its argument at `index`.
    mutating func replaceOperand(_ index: Int, with operand: Operand) throws {
        try changeComputation { _, value in value.replaceOperand(index, with: operand) }
    }

    /// Replaces the arguments of the call the statement computes with `arguments`.
    mutating func replaceArguments(with arguments: [CallArgument]) throws {
        guard case .compute(let destination, .call(let callee, _), let range) = self else { throw MissingPart.call }
        self = .compute(destination: destination, value: .call(callee, arguments: arguments), range: range)
    }

    /// Replaces the place the statement stores its value in with `place`.
    mutating func replaceDestination(with place: Place) throws {
        try changeComputation { destination, _ in destination = Destination(place, at: nowhere) }
    }

    /// Changes, by `change`, where the statement stores the value it computes, and the value.
    private mutating func changeComputation(by change: (inout Destination?, inout Rvalue) -> Void) throws {
        guard case .compute(var destination, var value, let range) = self else { throw MissingPart.computation }
        change(&destination, &value)
        self = .compute(destination: destination, value: value, range: range)
    }
}

extension Rvalue {
    /// Replaces, with `operand`, the operand at `index`, in the order the value evaluates its operands. A call's
    /// operand is its argument at `index`.
    fileprivate mutating func replaceOperand(_ index: Int, with operand: Operand) {
        self = switch self {
        case .operand: .operand(operand)
        case .unary(let op, _): .unary(op, operand)
        case .binary(let op, let left, let right): index == 0 ? .binary(op, operand, right) : .binary(op, left, operand)
        case .call(let callee, let arguments):
            .call(callee, arguments: arguments.replacingElement(at: index, with: .operand(operand)))
        case .array(let elements, let element): .array(elements.replacingElement(at: index, with: operand), of: element)
        case .filledArray(_, let count): .filledArray(operand, count: count)
        case .index(_, let count): .index(operand, below: count)
        }
    }
}

extension Array {
    /// The array with its element at `index` replaced by `element`.
    fileprivate func replacingElement(at index: Int, with element: Element) -> [Element] {
        var replaced = self
        replaced[index] = element
        return replaced
    }
}

/// A part of lowered IR that a test changes, which the IR doesn't have.
enum MissingPart: Error {
    case beginning(of: AccessID)
    case branch
    case call
    case computation
    case local
}

/// Where the source names a value that no source gives, which only a test puts in the IR.
let nowhere = SourceRange(SourceLocation(line: 1, column: 1, offset: 0), SourceLocation(line: 1, column: 1, offset: 0))
