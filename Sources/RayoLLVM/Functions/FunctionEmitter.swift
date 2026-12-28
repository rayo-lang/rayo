import LLVM
import RayoCheckedModule
import RayoIR
import RayoSource

/// Emits one function's body into an LLVM function. Each local lies in a place of its own: a stack slot, or the
/// memory a pointer the function is passed points to.
struct FunctionEmitter {
    /// A pointer to a place, a local's or a field inside it, and the type of the value there.
    struct Address {
        var pointer: PointerValue
        var type: RayoType
    }

    /// An access the body has begun: the place it reaches, and that place's address, found where the access began.
    struct BegunAccess {
        var place: Place
        var address: Address
    }

    /// The value an operand gives: a constant, or the place that holds it, which is read only where it is used.
    enum OperandValue {
        case constant(AnyValue, RayoType)
        case place(Address)

        var type: RayoType {
            switch self {
            case .constant(_, let type):
                type
            case .place(let address):
                address.type
            }
        }
    }

    /// The one place a function returns from where slots that a pointer may reach live until then. Every `return` goes
    /// on to it, so each slot's life ends once, however many of them the body has.
    struct SharedReturn {
        let block: LLVM.BasicBlock
        /// The slots whose lives end there.
        let slots: [PointerValue]
        /// Each LLVM block that goes on to it, with the scalars that the function returns from there.
        var arrivals: [(scalars: [AnyValue], from: LLVM.BasicBlock)] = []
    }

    /// The bytes of stack slots a function's fixed frame holds so far, and the most it may hold on the target, where
    /// the target limits it. It is a class so that the emitter's methods, which don't change the emitter, can add a
    /// slot.
    final class FixedFrame {
        /// The most bytes the frame's slots may take, or nil where they may take any number.
        private let room: Int?
        private var used = 0

        init(room: consuming Int?) {
            self.room = room
        }

        /// Whether the frame has room for a slot of `size` bytes aligned to `alignment`, which it then holds.
        func makesRoom(for size: borrowing Int, alignment: borrowing Int) -> Bool {
            guard let room else {
                return true
            }

            // The slot takes at most its size rounded up to its alignment, since LLVM may pad it to lie aligned.
            let taken = (size + alignment - 1) / alignment * alignment
            guard used + taken <= room else {
                return false
            }
            used += taken
            return true
        }
    }

    let body: IRBody
    /// The function whose body this emits.
    let declaration: FunctionDeclaration
    let llvmFunction: Function
    /// How the function's parameters and result are passed.
    let signature: LoweredSignature
    /// What a call of each of the program's functions reaches.
    let callTargets: [FunctionID: CallTarget]
    /// The function that destroys a value of each type whose values the program destroys.
    let destroyFunctions: [RayoType: DeclaredFunction]
    /// The LLVM types of the program's values.
    let types: LLVMTypes
    /// The panics the body emits, each a call of the runtime's panic.
    let panics: PanicEmitter
    let operators: OperatorEmitter
    /// The block that holds every stack slot, and goes on to the first IR block.
    let entry: LLVM.BasicBlock
    /// The bytes of stack slots the function's fixed frame holds so far, and may hold.
    let fixedFrame: FixedFrame
    /// Whether the body marks where each stack slot's life starts and ends, as the build says.
    let marksSlotLives: Bool
    /// The local that every `return` returns whole, which lies in the caller's result slot, or nil where there is none.
    let returned: LocalID?
    /// Every access the body begins, which says which locals a pointer may reach.
    let bodyAccesses: BodyAccesses
    /// The pointer to each local's place, indexed by `LocalID`.
    var places: [PointerValue] = []
    var blocks: [LLVM.BasicBlock] = []
    /// Where every `return` goes on to, or nil where each returns from the function itself.
    var sharedReturn: SharedReturn?
    /// Addresses computed at the start of each access, indexed by access ID.
    var accesses: [AccessID: BegunAccess] = [:]

    init(
        body: consuming IRBody,
        of declaration: consuming FunctionDeclaration,
        into declared: borrowing DeclaredFunction,
        callTargets: consuming [FunctionID: CallTarget],
        destroyFunctions: consuming [RayoType: DeclaredFunction],
        types: consuming LLVMTypes,
        runtimeDeclarations: consuming RuntimeDeclarations,
        in program: borrowing ModuleEmitter,
    ) {
        bodyAccesses = BodyAccesses(body)
        self.body = body
        self.declaration = declaration
        llvmFunction = declared.function
        signature = declared.signature
        returned = Self.returnedLocal(of: body, declaredAs: declaration, passing: declared.signature.result)
        self.callTargets = callTargets
        self.destroyFunctions = destroyFunctions
        self.types = types
        panics = PanicEmitter(into: declared.function, runtimeDeclarations: runtimeDeclarations, types: copy types)
        operators = OperatorEmitter(types: copy types, panics: panics)
        entry = program.context.appendBlock(named: "entry", to: declared.function)
        fixedFrame = FixedFrame(room: program.fixedFrameRoom)
        marksSlotLives = program.build.marksSlotLives
    }

    /// Emits the function body with one LLVM block for each IR block.
    mutating func emit(in program: borrowing ModuleEmitter) {
        // Allocate local storage and all branch targets before emitting instructions.
        program.builder.position(atEndOf: entry)
        places = makePlaces(with: program.builder)
        blocks = body.blocks.indices.map { program.context.appendBlock(named: "bb\($0)", to: llvmFunction) }
        sharedReturn = makeSharedReturn(in: program)

        // The start of an access dominates every use, even when its block has a higher ID.
        let reachable = body.reachableBlocksInPreorder()
        for id in reachable {
            emit(body.blocks[id.index], into: blocks[id.index], in: program)
        }
        emitSharedReturn(with: program.builder)

        // Unreachable blocks have no incoming ownership state. Give each an LLVM terminator.
        if reachable.count < blocks.count {
            for block in blocks where block.terminator == nil {
                program.builder.position(atEndOf: block)
                program.builder.unreachable()
            }
        }

        enterFirstBlock(with: program.builder)
    }

    /// Ends the entry block, once the body has allocated every slot it needs there, by going on to the first IR
    /// block.
    private func enterFirstBlock(with builder: borrowing Builder) {
        builder.position(atEndOf: entry)
        builder.branch(to: blocks[0])
    }

    private mutating func emit(
        _ block: borrowing RayoIR.BasicBlock,
        into llvmBlock: borrowing LLVM.BasicBlock,
        in program: borrowing ModuleEmitter,
    ) {
        program.builder.position(atEndOf: llvmBlock)
        for statement in block.statements {
            emit(statement, in: program)
        }
        // The terminator ends the block that the statements leave the builder in.
        emit(block.terminator, in: program)
    }

    private mutating func emit(_ statement: consuming Statement, in program: borrowing ModuleEmitter) {
        switch statement {
        case .compute(let destination, let rvalue, let range):
            emit(rvalue, into: destination?.place, at: range, in: program)

        // An access is its place's address, found once where it begins.
        case .begin(let id, let access):
            accesses[id] = BegunAccess(place: access.place, address: address(of: access.place, with: program.builder))

        // A declaration starts the life of its local's slot, and a retirement ends it, so that slots whose lives don't
        // overlap may share memory. A return ends the life of a slot that a pointer may reach until then.
        case .declare(let local) where local != returned:
            startLife(of: places[local.index], with: program.builder)
        case .retire(let local) where local != returned:
            endLife(of: places[local.index], with: program.builder)

        // A destruction calls the function that destroys values of the type.
        case .destroy(let destruction):
            destroy(destruction, in: program)
        case .drop(let elements, _):
            drop(elements, in: program)

        // A displaced value is copied out before a store writes over it. Where its place holds none, the bytes that
        // are copied mean nothing, and no code reads them.
        case .displace(let place, let temporary, let range):
            copyValue(
                of: .move(place, at: range),
                into: Place(root: .local(temporary)),
                with: program.builder,
            )

        // The local the function returns lies in its caller's slot, whose life the caller marks. The end of an access
        // emits nothing, since an access is only its place's address, and a dependence only keeps an access live for
        // the ownership checks, as keeping a local in use only does for them.
        case .declare,
            .retire,
            .end,
            .depend,
            .keepInUse:
            break
        }
    }

    /// Emits the instructions that compute an operation's value, and stores the value in the destination when there
    /// is one.
    private func emit(
        _ rvalue: consuming Rvalue,
        into destination: consuming Place?,
        at range: consuming SourceLocation,
        in program: borrowing ModuleEmitter,
    ) {
        switch rvalue {
        // An operand's value is copied as it is.
        case .operand(let operand):
            copyValue(of: operand, into: destination, with: program.builder)

        // An operator computes on its operands' values, as their type says.
        case .unary(let op, let operand):
            let type = operand.type(in: body, types: types.table)
            let value = operators.emit(op, on: read(operand, with: program.builder), of: type, at: range, in: program)
            keep(value, in: destination, with: program.builder)
        case .binary(let op, let left, let right):
            let type = left.type(in: body, types: types.table)
            let operands = (read(left, with: program.builder), read(right, with: program.builder))
            let value = operators.emit(op, operands.0, operands.1, of: type, at: range, in: program)
            keep(value, in: destination, with: program.builder)

        // A call passes its arguments as its function's signature says, or builds a struct from them.
        case .call(let callee, let arguments):
            call(callee, passing: arguments, into: destination, at: range, in: program)

        // An array is built from its elements' values.
        case .array(let elements, _):
            build(arrayOf: elements, into: destination, with: program.builder)

        // A filled array is built from copies of one value.
        case .filledArray(let value, let count):
            fill(destination, withCopiesOf: value, count: count, in: program)

        // An index is checked against its array's count before any code finds the element.
        case .index(let operand, let count):
            let value = read(operand, with: program.builder)
            checkIndex(value, below: count, at: range, in: program)
            keep(value, in: destination, with: program.builder)

        // A loop's next element is copied out before the counter passes it.
        case .nextElement(let elements):
            copyValue(of: .move(elements.next, at: range), into: destination, with: program.builder)
            advance(elements.counter, with: program.builder)
        }
    }

    /// Emits a copy of an operand's value into the destination. Where there is no destination it emits nothing,
    /// since reading a place changes nothing.
    private func copyValue(
        of operand: consuming Operand,
        into destination: consuming Place?,
        with builder: borrowing Builder
    ) {
        // Find the value, and note the local it lies in, if any.
        let sourceLocal = operand.place?.local
        let value = value(of: operand, with: builder)

        // A value that no place takes is dropped.
        guard let destination else {
            return
        }

        // An address can lead into the middle of another value, so only two locals are sure not to overlap in part.
        let mayPartlyOverlap = sourceLocal == nil || destination.local == nil
        copy(value, to: address(of: destination, with: builder), overlapping: mayPartlyOverlap, with: builder)
    }

    /// Emits the store of `value`, an operator's result, in `destination`, where there is one.
    func keep(_ value: borrowing AnyValue, in destination: consuming Place?, with builder: borrowing Builder) {
        // A value that no place takes is dropped.
        guard let destination else {
            return
        }
        store(value, at: address(of: destination, with: builder), with: builder)
    }

    private mutating func emit(_ terminator: consuming Terminator, in program: borrowing ModuleEmitter) {
        switch terminator {
        // A `goto` branches to the LLVM block made for its target.
        case .goto(let target):
            program.builder.branch(to: blocks[target.index])

        // A branch picks, on the condition's value, between the LLVM blocks made for its two targets.
        case .branch(let operand, let then, let otherwise):
            let value = read(operand, with: program.builder)
            // Checking takes only a Bool as a condition.
            guard let condition = Condition(value) else {
                preconditionFailure("the IR branches on a non-Bool")
            }
            program.builder.branch(if: condition, then: blocks[then.index], else: blocks[otherwise.index])

        case .switchInt(let operand, let targets, let fallback):
            guard case .scalar(let scalar) = operand.type(in: body, types: types.table) else {
                preconditionFailure("switch_int requires an integer")
            }
            let format = types.format(of: scalar)
            let value = format.value(read(operand, with: program.builder))
            let cases = targets.map { (format.constant($0.value), blocks[$0.block.index]) }
            program.builder.switchInt(value, cases: cases, otherwise: blocks[fallback.index])

        // A `return` returns its operand's value, or nothing where it has none.
        case .return(let result):
            emitReturn(result, with: program.builder)

        // A block that no path reaches ends in LLVM's `unreachable`.
        case .unreachable:
            program.builder.unreachable()
        }
    }
}
