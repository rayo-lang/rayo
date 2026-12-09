import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import RayoSemaTestSupport
import RayoSyntax
import Testing

/// IR that no lowering of a checked program makes, and what the verifier says is wrong with it. The IR is that of a
/// source, changed in Swift to break the rule.
struct IllTypedIR: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// What the source's `main` runs, after `program(running:)` declares what it may use.
    let main: String
    /// The name of the function the violation is in.
    var function = mainFunction
    /// Breaks the rule in the lowered program.
    let breaking: @Sendable (inout IRProgram) throws -> Void
    let message: String
}

@Suite("IR that breaks its types")
struct IllTypedIRTests {
    @Test(arguments: illTypedIR)
    func `is a violation that names its function and says what is wrong`(ir: IllTypedIR) throws {
        var program = try lowered(program(running: ir.main))
        try ir.breaking(&program)
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: ir.function, message: ir.message))
    }

    @Test func `IR that keeps its types has no violation`() throws {
        let program = try lowered("""
            struct Pair(var count: Int, var flag: Bool)
            func twice(_ n: Int) -> Int { n * 2 }
            func main() {
                var pair = Pair(count: -twice(3) % 4, flag: !(1 < 2))
                pair.count += 1
                if pair.flag == false && pair.count != 0 { print(pair.count / 2) }
                while pair.count >= 0 { pair.count -= 1 }
                print(pair.flag)
            }
            """, seeing: standInPrelude)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `two C functions of one symbol and the same types, one C function to C, have no violation`() throws {
        #expect(IRVerifier.verify(try twoCFunctionsOfOneSymbol(), from: .lowering) == nil)
    }

    @Test func `a second C function of a symbol, with other types, is a violation`() throws {
        var program = try twoCFunctionsOfOneSymbol()
        try program.changeDeclaration(of: "std.f(_: Int32)") { declaration in
            declaration.parameters[0].type = .int
            declaration.spellNameFromParameters()
        }
        // Checking refuses a C symbol that two declarations give other types. Std's functions come after the
        // program's, so the violation is of std's `f`.
        let message = "the IR declares the C function 'std.f(_: Int)' by the symbol 'f', which the C function "
            + "'main.f(_: Int32)' declares with other types"
        let violation = IRViolation(function: "std.f(_: Int)", message: message)
        #expect(IRVerifier.verify(program, from: .lowering) == violation)
    }

    @Test func `a comparison of two pointers to one type has no violation`() throws {
        let program = try lowered(program(running: """
            var x = 1
            let p = unsafe ptr(to: x)
            let q = unsafe ptr(to: mutable x)
            _ = p == q
            """))
        #expect(IRVerifier.verify(program, from: .lowering) == nil)
    }

    @Test func `a retirement of a parameter, whose place the call keeps until it returns, is a violation`() throws {
        var program = try lowered(program(running: "take(1)"))
        // Only the ownership stage writes a retirement, so only its IR can retire a parameter.
        try program.changeBody(of: "main.take(_: Int)") { body in
            body.blocks[0].statements.insert(.retire(LocalID(index: 0)), at: 0)
        }
        let message = "the IR retires the parameter %0 in its function's body"
        let violation = IRViolation(function: "main.take(_: Int)", message: message)
        #expect(IRVerifier.verify(program, from: .ownership) == violation)
    }

    @Test func `a primary initializer with a body, or that makes another type than its struct, is a violation`()
        throws {
        // Lowering gives a primary initializer no body, and checking makes it of its struct.
        let program = try lowered(program(running: "let pair = Pair(count: 1)\n_ = pair.count"))
        let initializer = "main.Pair(count: Int)"

        var withBody = program
        withBody.bodies[try program.id(of: initializer)] = try program.body(of: mainFunction)
        let hasBody = "the IR gives the primary initializer of 'Pair' a body"
        #expect(IRVerifier.verify(withBody, from: .lowering) == IRViolation(function: initializer, message: hasBody))

        var makingBool = program
        try makingBool.changeDeclaration(of: initializer) { $0.result = .bool }
        let makesBool = IRViolation(
            function: initializer, message: "the IR's primary initializer of 'Pair' makes Bool, where it makes Pair",
        )
        #expect(IRVerifier.verify(makingBool, from: .lowering) == makesBool)
    }

    @Test func `a C function with a body, or that a run starts at, is a violation`() throws {
        // A C function has no body to lower, and a run starts only at `main`.
        let program = try lowered(program(running: "_ = unsafe f(1)"))
        let f = "main.f(_: Int32)"
        let cFunction = try program.id(of: f)
        #expect(IRVerifier.verify(program, from: .lowering) == nil)

        var withBody = program
        withBody.bodies[cFunction] = try program.body(of: mainFunction)
        let hasBody = "the IR gives the C function '\(f)' a body"
        #expect(IRVerifier.verify(withBody, from: .lowering) == IRViolation(function: f, message: hasBody))

        var startingRun = program
        startingRun.main = cFunction
        let startsRun = "the IR starts a run at the C function '\(f)'"
        #expect(IRVerifier.verify(startingRun, from: .lowering) == IRViolation(function: f, message: startsRun))
    }

    @Test func `a wrapping operator is named as one`() throws {
        var program = try lowered(program(running: "let a = 1\nlet b = 2\n_ = a + b"))
        // Lowering checks the overflow of each operator it writes, so the test makes the addition wrap.
        try program.changeLastStatement { statement, body in
            guard case .compute(let destination, .binary(_, _, let right), let range) = statement else {
                throw MissingPart.computation
            }
            let value = Rvalue.binary(.add(.wrapping), body.readOfNewTemporary(.bool), right)
            statement = .compute(destination: destination, value: value, range: range)
        }
        let message = "the IR gives 'wrapping +' an operand of type Bool, where it takes an integer"
        #expect(IRVerifier.verify(program, from: .lowering) == IRViolation(function: mainFunction, message: message))
    }
}

/// The qualified names of the functions of a test program whose bodies the tests break.
private let mainFunction = "main.main()"
private let setFlag = "main.setFlag(_: mutable &Bool)"
private let setCount = "main.setCount(_: mutable &Pair)"
private let setArray = "main.setArray(_: mutable &[2 of Int])"
private let fillArray = "main.fillArray(_: mutable &[2 of Int])"

/// The type of `Pair`, the first struct `program(running:)` declares.
private let pair = RayoType.named(.structure(StructID(index: 0, name: "Pair")))

/// A program that declares `Pair`, a struct of one Int `count`, and functions that `main` may call, and whose `main`
/// runs `main`. Checking drops each function that `main` doesn't call.
private func program(running main: String) -> String {
    """
    struct Pair(var count: Int)
    extern(c) func f(_ n: Int32) -> Bool
    func show(_ n: &Int) {}
    func take(_ n: Int) { _ = n }
    func bump(_ n: mutable &Int) {}
    func both(_ m: &Int, _ n: &Int) {}
    func kept(_ n: mutable &Int) -> *Int { unsafe ptr(to: n) }
    func viewed(_ n: &Int) -> *Int { unsafe ptr(to: n) }
    func nothing() {}
    func one() -> Int { 1 }
    func setFlag(_ flag: mutable &Bool) { flag = true }
    func setCount(_ pair: mutable &Pair) { pair.count = 2 }
    func setArray(_ array: mutable &[2 of Int]) { array = [1, 2] }
    func fillArray(_ array: mutable &[2 of Int]) { array = .init(repeating: 0) }
    func main() {
    \(main)
    }
    """
}

/// A program that declares the C function `f` twice, of one symbol and the same types: once in std's place, which
/// `callF` calls, and once in its own module, which `main` calls.
private func twoCFunctionsOfOneSymbol() throws -> IRProgram {
    let prelude = Parser.parse("""
        extern(c) func f(_ n: Int32) -> Bool
        func callF() -> Bool { unsafe f(1) }
        """).file
    return try lowered("""
        extern(c) func f(_ n: Int32) -> Bool
        func main() {
            _ = callF()
            _ = unsafe f(2)
        }
        """, seeing: prelude)
}

extension IRProgram {
    /// Changes, by `change`, the last statement of `function`, which may add locals to the body.
    fileprivate mutating func changeLastStatement(
        of function: String = mainFunction, by change: (inout Statement, inout IRBody) throws -> Void,
    ) throws {
        try changeBody(of: function) { try $0.changeLastStatement(by: change) }
    }

    /// Changes the terminator of the block of `function` at `index` by `change`, which may add locals to the body.
    fileprivate mutating func changeTerminator(
        of function: String = mainFunction, at index: Int = 0,
        by change: (inout Terminator, inout IRBody) throws -> Void,
    ) throws {
        try changeBody(of: function) { body in
            var terminator = body.blocks[index].terminator
            try change(&terminator, &body)
            body.blocks[index].terminator = terminator
        }
    }
}

/// Replaces each operand of the last statement of `function`, at an index that `types` holds, with a read of a new
/// temporary of the type it holds for the index.
private func replacingOperands(
    _ types: [Int: RayoType], ofLastStatementOf function: String = mainFunction,
) -> @Sendable (inout IRProgram) throws -> Void {
    { program in
        try program.changeLastStatement(of: function) { statement, body in
            for (index, type) in types { try statement.replaceOperand(index, with: body.readOfNewTemporary(type)) }
        }
    }
}

/// The C function `f`, its parameter changed by `change`, and named for its parameters.
private func changingCParameter(_ change: @escaping @Sendable (inout FunctionParameter) -> Void)
    -> @Sendable (inout IRProgram) throws -> Void {
    { program in
        try program.changeDeclaration(of: "main.f(_: Int32)") { declaration in
            change(&declaration.parameters[0])
            declaration.spellNameFromParameters()
        }
    }
}

/// Changes the parameters of `Pair`'s primary initializer by `change`, and names it for them.
private func changingInitializer(_ change: @escaping @Sendable (inout [FunctionParameter]) -> Void)
    -> @Sendable (inout IRProgram) throws -> Void {
    { program in
        try program.changeDeclaration(of: "main.Pair(count: Int)") { declaration in
            change(&declaration.parameters)
            declaration.spellNameFromParameters()
        }
    }
}

/// Changes, by `change`, the access `index` that `main` begins.
private func changingAccess(_ index: Int, _ change: @escaping @Sendable (inout Access) -> Void)
    -> @Sendable (inout IRProgram) throws -> Void {
    { program in try program.changeBody(of: mainFunction) { try $0.changeAccess(AccessID(index: index), by: change) } }
}

/// Replaces the arguments of the call that `main` makes last with those `arguments` gives, from `main`'s body.
private func passing(_ arguments: @escaping @Sendable (IRBody) throws -> [CallArgument])
    -> @Sendable (inout IRProgram) throws -> Void {
    { program in
        try program.changeLastStatement { statement, body in try statement.replaceArguments(with: arguments(body)) }
    }
}

/// A read of the local the source declares as `name`, in `body`, or a move of it where `moving`.
private func reading(_ name: String, in body: IRBody, moving: Bool = false) throws -> Operand {
    let place = Place(root: .local(try body.local(named: name)))
    return moving ? .move(place, at: nowhere) : .read(place, at: nowhere)
}

/// The first access a body begins.
private let firstAccess = CallArgument.access(AccessID(index: 0))

private let cTypes = "where C takes and returns integers, Bools and pointers"

private let illTypedIR = [
    IllTypedIR(
        testDescription: "a C function that borrows its argument",
        main: "_ = unsafe f(1)",
        function: "main.f(_: &Int)",
        breaking: changingCParameter { $0 = FunctionParameter(label: nil, convention: .borrowed, type: .int) },
        message: "the IR's C function 'main.f(_: &Int)' takes &Int, \(cTypes)",
    ),
    IllTypedIR(
        testDescription: "a C function that takes a struct",
        main: "_ = unsafe f(1)",
        function: "main.f(_: Pair)",
        breaking: changingCParameter { $0.type = pair },
        message: "the IR's C function 'main.f(_: Pair)' takes Pair, \(cTypes)",
    ),
    IllTypedIR(
        testDescription: "a C function that returns an array",
        main: "_ = unsafe f(1)",
        function: "main.f(_: Int32)",
        breaking: { program in
            try program.changeDeclaration(of: "main.f(_: Int32)") { $0.result = .array(count: 2, element: .int) }
        },
        message: "the IR's C function 'main.f(_: Int32)' returns [2 of Int], \(cTypes)",
    ),
    IllTypedIR(
        testDescription: "an operator given an operand of a type it doesn't take",
        main: "let a = 1\nlet b = 2\n_ = a + b",
        breaking: replacingOperands([0: .bool]),
        message: "the IR gives '+' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "a division by a Bool",
        main: "let a = 1\nlet b = 2\n_ = a / b",
        breaking: replacingOperands([1: .bool]),
        message: "the IR gives '/' an operand of type Bool, where it takes Int",
    ),
    IllTypedIR(
        testDescription: "a remainder of a Bool",
        main: "let a = 1\nlet b = 2\n_ = a % b",
        breaking: replacingOperands([0: .bool]),
        message: "the IR gives '%' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "negation of a Bool",
        main: "let a = 1\n_ = -a",
        breaking: replacingOperands([0: .bool]),
        message: "the IR gives '-' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "'!' of an Int",
        main: "let a = true\n_ = !a",
        breaking: replacingOperands([0: .int]),
        message: "the IR gives '!' an operand of type Int, where it takes Bool",
    ),
    IllTypedIR(
        testDescription: "a comparison of a Bool with an Int",
        main: "let a = true\nlet b = false\n_ = a == b",
        breaking: replacingOperands([1: .int]),
        message: "the IR gives '==' an operand of type Int, where it takes Bool",
    ),
    IllTypedIR(
        testDescription: "a comparison of an Int with a Bool",
        main: "let a = 1\nlet b = 2\n_ = a < b",
        breaking: replacingOperands([1: .bool]),
        message: "the IR gives '<' an operand of type Bool, where it takes Int",
    ),
    IllTypedIR(
        testDescription: "an ordering of two Bools",
        main: "let a = 1\nlet b = 2\n_ = a < b",
        breaking: replacingOperands([0: .bool, 1: .bool]),
        message: "the IR gives '<' an operand of type Bool, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "an ordering of two pointers",
        main: "let a = 1\nlet b = 2\n_ = a < b",
        breaking: replacingOperands([0: .pointer(.int), 1: .pointer(.int)]),
        message: "the IR gives '<' an operand of type *Int, where it takes an integer",
    ),
    IllTypedIR(
        testDescription: "a comparison of pointers to two types",
        main: "let a = 1\nlet b = 2\n_ = a == b",
        breaking: replacingOperands([0: .pointer(.int), 1: .pointer(.bool)]),
        message: "the IR gives '==' an operand of type *Bool, where it takes *Int",
    ),
    IllTypedIR(
        testDescription: "a comparison of two structs",
        main: "let a = 1\nlet b = 2\n_ = a == b",
        breaking: replacingOperands([0: pair, 1: pair]),
        message: "the IR gives '==' an operand of type Pair, where it takes a scalar or a pointer",
    ),
    IllTypedIR(
        testDescription: "a branch on an Int",
        main: "let a = true\nif a { nothing() }",
        breaking: { program in
            try program.changeTerminator { terminator, body in
                guard case .branch(_, let then, let otherwise) = terminator else { throw MissingPart.branch }
                terminator = .branch(body.readOfNewTemporary(.int), then: then, otherwise: otherwise)
            }
        },
        message: "the IR branches on a value of type Int, where it takes Bool",
    ),
    IllTypedIR(
        testDescription: "a store of an Int in a Bool",
        main: "var flag = false\nsetFlag(mutable flag)\n_ = flag",
        function: setFlag,
        breaking: replacingOperands([0: .int], ofLastStatementOf: setFlag),
        message: "the IR stores a value of type Int in a place of type Bool",
    ),
    IllTypedIR(
        testDescription: "a store of a Bool in an Int field",
        main: "var pair = Pair(count: 1)\nsetCount(mutable pair)\n_ = pair.count",
        function: setCount,
        breaking: replacingOperands([0: .bool], ofLastStatementOf: setCount),
        message: "the IR stores a value of type Bool in a place of type Int",
    ),
    IllTypedIR(
        testDescription: "a store in a field of an Int",
        main: "var pair = Pair(count: 1)\nsetCount(mutable pair)\n_ = pair.count",
        function: setCount,
        breaking: { program in
            try program.changeLastStatement(of: setCount) { statement, body in
                try statement.replaceDestination(with: body.placeOfNewTemporary(.int, steps: [.field(0)]))
            }
        },
        message: "the IR names field 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a call given an argument of a type its function doesn't take",
        main: "let u: UInt = 1\n_ = Int(u)",
        breaking: replacingOperands([0: .bool]),
        message: "the IR passes 'Int(_: UInt)' an argument of type Bool, where it takes UInt",
    ),
    IllTypedIR(
        testDescription: "a call given an access to a place of a type its function doesn't take",
        main: "let x = 1\n_ = unsafe ptr(to: x)",
        breaking: { program in
            try program.changeBody(of: mainFunction) { body in
                let flag = body.placeOfNewTemporary(.bool)
                try body.changeAccess(AccessID(index: 0)) { $0.place = flag }
            }
        },
        message: "the IR passes 'ptr(to: &Int)' an argument of type Bool, where it takes Int",
    ),
    IllTypedIR(
        testDescription: "an access to a field that its place's value doesn't have",
        main: "let x = 1\nshow(x)",
        breaking: changingAccess(0) { $0.place = $0.place.appending(.field(0)) },
        message: "the IR names field 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a call of the conversion from a UInt given an Int",
        main: "let u: UInt = 1\n_ = Int(u)",
        breaking: passing { _ in [.operand(.constant(.integer(1, .int)))] },
        message: "the IR passes 'Int(_: UInt)' an argument of type Int, where it takes UInt",
    ),
    IllTypedIR(
        testDescription: "a call given too few arguments",
        main: "let u: UInt = 1\n_ = Int(u)",
        breaking: passing { _ in [] },
        message: "the IR passes 'Int(_: UInt)' 0 arguments, where it takes 1",
    ),
    IllTypedIR(
        testDescription: "a call given too many arguments",
        main: "let u: UInt = 1\n_ = Int(u)",
        breaking: passing { body in [.operand(try reading("u", in: body)), .operand(try reading("u", in: body))] },
        message: "the IR passes 'Int(_: UInt)' 2 arguments, where it takes 1",
    ),
    IllTypedIR(
        testDescription: "a call given one argument too few",
        main: "let x = 1\nlet y = 2\nboth(x, y)",
        breaking: passing { _ in [firstAccess] },
        message: "the IR passes 'both(_: &Int, _: &Int)' 1 argument, where it takes 2",
    ),
    IllTypedIR(
        testDescription: "a store of what a call that returns nothing gives",
        main: "nothing()",
        breaking: { program in
            try program.changeLastStatement { statement, body in
                try statement.replaceDestination(with: body.placeOfNewTemporary(.int))
            }
        },
        message: "the IR stores a value of type Void in a place of type Int",
    ),
    IllTypedIR(
        testDescription: "a return of a Bool from a function that returns an Int",
        main: "_ = one()",
        function: "main.one()",
        breaking: { try $0.changeTerminator(of: "main.one()") { $0 = .return($1.readOfNewTemporary(.bool)) } },
        message: "the IR returns a value of type Bool from a function that returns Int",
    ),
    IllTypedIR(
        testDescription: "a return of nothing from a function that returns an Int",
        main: "_ = one()",
        function: "main.one()",
        breaking: { try $0.changeTerminator(of: "main.one()") { terminator, _ in terminator = .return(nil) } },
        message: "the IR returns nothing from a function that returns Int",
    ),
    IllTypedIR(
        testDescription: "a return of a value from a function that returns Void",
        main: "nothing()",
        function: "main.nothing()",
        breaking: { try $0.changeTerminator(of: "main.nothing()") { $0 = .return($1.readOfNewTemporary(.bool)) } },
        message: "the IR returns a value of type Bool from a function that returns Void",
    ),
    IllTypedIR(
        testDescription: "an array of elements of another type than it names",
        main: "var array: [2 of Int] = [0, 0]\nsetArray(mutable array)\n_ = array[0]",
        function: setArray,
        breaking: replacingOperands([1: .bool], ofLastStatementOf: setArray),
        message: "the IR makes an array of Int from an element of type Bool",
    ),
    IllTypedIR(
        testDescription: "an array stored in an array of more elements",
        main: "var array: [2 of Int] = [0, 0]\nsetArray(mutable array)\n_ = array[0]",
        function: setArray,
        breaking: { program in
            try program.changeLastStatement(of: setArray) { statement, body in
                try statement.replaceDestination(with: body.placeOfNewTemporary(.array(count: 3, element: .int)))
            }
        },
        message: "the IR stores a value of type [2 of Int] in a place of type [3 of Int]",
    ),
    IllTypedIR(
        testDescription: "a filled array of another type than its place's",
        main: "var array: [2 of Int] = [0, 0]\nfillArray(mutable array)\n_ = array[0]",
        function: fillArray,
        breaking: replacingOperands([0: .bool], ofLastStatementOf: fillArray),
        message: "the IR stores a value of type [2 of Bool] in a place of type [2 of Int]",
    ),
    IllTypedIR(
        testDescription: "a function whose name spells another convention than its parameter's",
        main: "let x = 1\nshow(x)",
        function: "main.show(_: Int)",
        breaking: { try $0.changeDeclaration(of: "main.show(_: &Int)") { $0.name = "show(_: Int)" } },
        message: "the IR names the function 'show(_: Int)', where its parameters name it 'show(_: &Int)'",
    ),
    IllTypedIR(
        testDescription: "a function whose name spells another label than its parameter's",
        main: "let x = 1\nshow(x)",
        function: "main.show(by: &Int)",
        breaking: { try $0.changeDeclaration(of: "main.show(_: &Int)") { $0.name = "show(by: &Int)" } },
        message: "the IR names the function 'show(by: &Int)', where its parameters name it 'show(_: &Int)'",
    ),
    IllTypedIR(
        testDescription: "a primary initializer whose name spells another type than its parameter's",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        function: "main.Pair(count: Bool)",
        breaking: { try $0.changeDeclaration(of: "main.Pair(count: Int)") { $0.name = "Pair(count: Bool)" } },
        message: "the IR names the function 'Pair(count: Bool)', where its parameters name it 'Pair(count: Int)'",
    ),
    IllTypedIR(
        testDescription: "a primary initializer that takes fewer values than its struct has fields",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        function: "main.Pair()",
        breaking: changingInitializer { $0 = [] },
        message: "the IR's primary initializer of 'Pair' takes (), where it takes (count: Int)",
    ),
    IllTypedIR(
        testDescription: "a primary initializer that takes a value of another type than its struct's field",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        function: "main.Pair(count: Bool)",
        breaking: changingInitializer { $0[0].type = .bool },
        message: "the IR's primary initializer of 'Pair' takes (count: Bool), where it takes (count: Int)",
    ),
    IllTypedIR(
        testDescription: "a primary initializer that borrows its struct's field",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        function: "main.Pair(count: &Int)",
        breaking: changingInitializer { $0[0].convention = .borrowed },
        message: "the IR's primary initializer of 'Pair' takes (count: &Int), where it takes (count: Int)",
    ),
    IllTypedIR(
        testDescription: "a run that starts at a primary initializer",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        function: "main.Pair(count: Int)",
        breaking: { $0.main = try $0.id(of: "main.Pair(count: Int)") },
        message: "the IR starts a run at the primary initializer of 'Pair', which has no body",
    ),
    IllTypedIR(
        testDescription: "a parameter whose local borrows, where the function owns its argument",
        main: "take(1)",
        function: "main.take(_: Int)",
        breaking: { program in
            try program.changeBody(of: "main.take(_: Int)") { body in
                guard case .source(let name, _, let type, let range) = body.locals[0] else { throw MissingPart.local }
                body.locals[0] = .source(name: name, kind: .parameter(.borrowed), type: type, range: range)
            }
        },
        message: "the IR declares %0 as a parameter of &Int, where its function declares a parameter of Int",
    ),
    IllTypedIR(
        testDescription: "a local that is no parameter, where the function declares one",
        main: "let x = 1\nshow(x)",
        function: "main.show(_: &Int)",
        breaking: { program in
            try program.changeBody(of: "main.show(_: &Int)") { body in
                guard case .source(let name, _, let type, let range) = body.locals[0] else { throw MissingPart.local }
                body.locals[0] = .source(name: name, kind: .var, type: type, range: range)
            }
        },
        message: "the IR declares %0 as no parameter, where its function declares a parameter of &Int",
    ),
    IllTypedIR(
        testDescription: "a declaration of a parameter, whose argument holds its value from the start",
        main: "let x = 1\nshow(x)",
        function: "main.show(_: &Int)",
        breaking: { program in
            try program.changeBody(of: "main.show(_: &Int)") { body in
                body.blocks[0].statements.insert(.declare(LocalID(index: 0)), at: 0)
            }
        },
        message: "the IR declares the parameter %0 in its function's body",
    ),
    IllTypedIR(
        testDescription: "a read on another target of a temporary, which no source code names",
        main: "let a = 1\nif a > 0 { nothing() }",
        breaking: { program in
            try program.changeBody(of: mainFunction) { body in
                guard body.locals.count == 2, case .temporary = body.locals[1] else { throw MissingPart.local }
                body.blocks[0].statements.append(.otherTargetRead(LocalID(index: 1)))
            }
        },
        message: "the IR reads the temporary %1 on another target",
    ),
    IllTypedIR(
        testDescription: "a call that passes an access to an owned parameter",
        main: "let x = 1\nshow(x)\ntake(x)",
        breaking: passing { _ in [firstAccess] },
        message: "the IR passes 'take(_: Int)' a read access, where it takes a constant or a value",
    ),
    IllTypedIR(
        testDescription: "a call that passes a value to a mutable parameter",
        main: "var x = 1\nbump(mutable x)",
        breaking: passing { body in [.operand(try reading("x", in: body))] },
        message: "the IR passes 'bump(_: mutable &Int)' a value, where it takes a modify access",
    ),
    IllTypedIR(
        testDescription: "a call that passes a modify access to a borrowed parameter",
        main: "let x = 1\nshow(x)",
        breaking: changingAccess(0) { $0.kind = .modify },
        message: "the IR passes 'show(_: &Int)' a modify access, where it takes a constant or a read access",
    ),
    IllTypedIR(
        testDescription: "a call that passes a place's value to a borrowed parameter, with no access to the place",
        main: "let x = 1\nshow(x)",
        breaking: passing { body in [.operand(try reading("x", in: body))] },
        message: "the IR passes 'show(_: &Int)' a value, where it takes a constant or a read access",
    ),
    IllTypedIR(
        testDescription: "a call that moves a place's value into a borrowed parameter",
        main: "let x = 1\nshow(x)",
        breaking: passing { body in [.operand(try reading("x", in: body, moving: true))] },
        message: "the IR passes 'show(_: &Int)' a value, where it takes a constant or a read access",
    ),
    IllTypedIR(
        testDescription: "a 'ptr(to:)' lent its place by an access that doesn't say the call keeps the address",
        main: "var x = 1\n_ = unsafe ptr(to: mutable x)",
        breaking: changingAccess(0) { $0.isAddressed = false },
        message: "the IR passes 'ptr(to: mutable &Int)' a modify access, where it takes an addressed modify access",
    ),
    IllTypedIR(
        testDescription: "a 'ptr(to:)' passed a constant, which no place holds",
        main: "let x = 1\n_ = unsafe ptr(to: x)",
        breaking: passing { _ in [.operand(.constant(.integer(1, .int)))] },
        message: "the IR passes 'ptr(to: &Int)' a constant, where it takes an addressed access",
    ),
    IllTypedIR(
        testDescription: "a function that may keep an address, in the pointer it returns, lent a place by an access "
            + "that doesn't say so",
        main: "var x = 1\n_ = kept(mutable x)",
        breaking: changingAccess(0) { $0.isAddressed = false },
        message: "the IR passes 'kept(_: mutable &Int)' a modify access, where it takes an addressed modify access",
    ),
    IllTypedIR(
        testDescription: "a function that keeps no address lent a place by an access that says it may",
        main: "var x = 1\nbump(mutable x)",
        breaking: changingAccess(0) { $0.isAddressed = true },
        message: "the IR passes 'bump(_: mutable &Int)' an addressed modify access, where it takes a modify access",
    ),
    IllTypedIR(
        testDescription: "a function that may keep an address, in the pointer it returns, lent a place to read by an "
            + "access that doesn't say so",
        main: "let x = 1\n_ = viewed(x)",
        breaking: changingAccess(0) { $0.isAddressed = false },
        message: "the IR passes 'viewed(_: &Int)' a read access, where it takes an addressed read access",
    ),
    IllTypedIR(
        testDescription: "a function that keeps no address lent a place to read by an access that says it may",
        main: "let x = 1\nshow(x)",
        breaking: changingAccess(0) { $0.isAddressed = true },
        message: "the IR passes 'show(_: &Int)' an addressed read access, where it takes a read access",
    ),
    IllTypedIR(
        testDescription: "a read of a field of an Int",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        breaking: { program in
            try program.changeLastStatement { statement, body in
                try statement.replaceOperand(0, with: body.readOfNewTemporary(.int, steps: [.field(0)]))
            }
        },
        message: "the IR names field 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a read of a field that a struct doesn't have",
        main: "let pair = Pair(count: 1)\n_ = pair.count",
        breaking: { program in
            try program.changeLastStatement { statement, body in
                let place = Place(root: .local(try body.local(named: "pair")), steps: [.field(1)])
                try statement.replaceOperand(0, with: .read(place, at: nowhere))
            }
        },
        message: "the IR names field 1 of a value of type Pair",
    ),
    IllTypedIR(
        testDescription: "a read of an element of an Int",
        main: "let array: [2 of Int] = [1, 2]\n_ = array[0]",
        breaking: { program in
            try program.changeLastStatement { statement, body in
                try statement.replaceOperand(0, with: body.readOfNewTemporary(.int, steps: [.element(0)]))
            }
        },
        message: "the IR names element 0 of a value of type Int",
    ),
    IllTypedIR(
        testDescription: "a read of an element past an array's end",
        main: "let array: [2 of Int] = [1, 2]\n_ = array[0]",
        breaking: { program in
            try program.changeLastStatement { statement, body in
                let place = Place(root: .local(try body.local(named: "array")), steps: [.element(2)])
                try statement.replaceOperand(0, with: .read(place, at: nowhere))
            }
        },
        message: "the IR names element 2 of a value of type [2 of Int]",
    ),
    // `array` is `%0`, `i` is `%1` and `n` is `%2`, since a body's source locals come first, in the source's order.
    IllTypedIR(
        testDescription: "a read of an element at an index that an Int local holds",
        main: "let array: [2 of Int] = [1, 2]\nlet i: UInt = 1\nlet n = 1\n_ = n\n_ = array[i]",
        breaking: { program in
            try program.changeLastStatement { statement, body in
                let n = try body.local(named: "n")
                let place = Place(root: .local(try body.local(named: "array")), steps: [.elementAt(n)])
                try statement.replaceOperand(0, with: .read(place, at: nowhere))
            }
        },
        message: "the IR names element at %2 of a value of type [2 of Int]",
    ),
    IllTypedIR(
        testDescription: "an index that an Int gives",
        main: "let array: [2 of Int] = [1, 2]\nlet i: UInt = 1\n_ = array[i]",
        breaking: { program in
            try program.changeBody(of: mainFunction) { body in
                let indexing = try #require(body.blocks[0].statements.firstIndex { statement in
                    guard case .compute(_, .index, _) = statement else { return false }
                    return true
                })
                try body.blocks[0].statements[indexing].replaceOperand(0, with: .constant(.integer(1, .int)))
            }
        },
        message: "the IR indexes with a value of type Int",
    ),
]
