import RayoCheckedModule
import RayoIR
import RayoLoweringTestSupport
import Testing

/// The declarations the tests' bodies use: a struct and an enum that aren't implicitly copyable, and what makes, takes
/// and borrows them.
private let declarations = """
    struct Hit(var damage: Int)
    struct Enemy(var hit: Hit, var hits: [2 of Hit]) {
        consuming func end() -> Hit { consume hit }
    }
    enum State { case idle, struck(Hit) }
    func hit(_ n: Int) -> Hit { Hit(damage: n) }
    func enemy(_ n: Int) -> Enemy { Enemy(hit: hit(n), hits: [hit(n), if n > 1 { hit(2) } else { hit(3) }]) }
    func state() -> State { .struck(hit(4)) }
    func take(_ h: Hit) -> Int { h.damage }
    func show(_ h: &Hit) {}
    """

@Suite("Taking values")
struct TakenValueTests {
    // A read leaves the value where it lies, so a position that takes the value would give it a second owner.
    @Test(arguments: [
        // A local, and what an assignment changes.
        "let h = if c { hit(1) } else { hit(2) }\nshow(h)",
        "var h = hit(1)\nshow(h)\nh = if c { hit(2) } else { hit(3) }\nshow(h)",
        "let h = unsafe {\nlet t = hit(1)\nconsume t\n}\nshow(h)",
        "let h = enemy(1).hit\nshow(h)",
        // An argument, a receiver and a payload.
        "_ = take(hit(1))",
        "_ = take(if c { hit(1) } else { consume a })",
        "_ = take(hit(1)) + take(hit(2))",
        "_ = enemy(1).end()",
        "let s = if c { State.struck(hit(1)) } else { .idle }\nwhen consume s { .struck(h) { show(h) } .idle {} }",
        // An element.
        "let all = [hit(1), if c { hit(2) } else { hit(3) }, consume a]\nshow(all[0])",
        // What a loop and a `when` go over.
        "for h in enemy(1).hits { show(h) }",
        "for h in if c { [hit(1)] } else { [hit(2)] } { show(h) }",
        "when state() { .struck(h) { show(h) } .idle {} }",
        "when if c { state() } else { .idle } { .struck(h) { _ = take(consume h) } .idle {} }",
    ])
    func `a value that isn't implicitly copyable is moved where a position takes it`(statements: String) throws {
        let body = "let c = true\nlet a = hit(9)\n\(statements)"
        let program = try lowered("func main() {\n\(body)\n}\n\(declarations)")
        #expect(copies(in: program) == [])
    }

    @Test(arguments: [
        "return hit(1)",
        "return if c { hit(1) } else { hit(2) }",
        "return unsafe {\nlet t = hit(1)\nconsume t\n}",
        "for h in &enemy(1).hits {\nif c { return hit(h.damage) }\n}\nreturn hit(2)",
        "for h in enemy(1).hits {\nif c { return consume h }\n}\nreturn hit(2)",
        "when state() { .struck(h) { return consume h } .idle { return hit(1) } }",
    ])
    func `a value that isn't implicitly copyable is moved out as the function's result`(statements: String) throws {
        let program = try lowered("func main() { _ = f(true) }\nfunc f(_ c: Bool) -> Hit {\n\(statements)\n}\n"
            + declarations)
        #expect(copies(in: program) == [])
    }

    // A guard's value is stored before the names it reads end, so the temporary that held it gives it up. A dropped
    // value has nothing to take it, so it stays in its temporary.
    @Test func `a guard's value moves out of its temporary, and a dropped one stays in it`() throws {
        let source = """
            func main() {
                let c = true
                _ = c && c
                when state() { .struck(h) where c || h.damage > 3 { show(h) } else {} }
            }
            """
        try expectLowering(of: "\(source)\n\(declarations)", toMatch: "guard-and-dropped-value")
    }
}

/// The places that `program` reads a value out of where the operation takes it as its own, though the value isn't
/// implicitly copyable, each as its function's name and the place.
private func copies(in program: borrowing IRModule) -> [String] {
    var copies: [String] = []
    for (id, body) in program.definedFunctions {
        for operand in body.blocks.flatMap(takenOperands) {
            guard case .read(let place, _) = operand,
                  program.types.copyability(of: place.type(in: body, types: program.types)) != .implicit
            else {
                continue
            }
            copies.append("\(program.functions[id].qualifiedName) reads \(place)")
        }
    }
    return copies
}

/// The operands of `block` whose values something takes: a place that stores one, a call, an array or the caller.
private func takenOperands(in block: BasicBlock) -> [Operand] {
    // Gather what each statement takes.
    let taken = block.statements.flatMap { statement -> [Operand] in
        guard case .compute(let destination, let value, _) = statement else {
            return []
        }
        return switch value {
        case .operand(let operand):
            destination == nil ? [] : [operand]
        case .call(_, let arguments):
            arguments.compactMap { argument in
                if case .operand(let operand) = argument {
                    operand
                } else {
                    nil
                }
            }
        case .array(let elements, _):
            elements
        case .unary,
            .binary,
            .filledArray,
            .index,
            .nextElement:
            []
        }
    }

    // Add what the caller takes.
    guard case .return(let result?) = block.terminator else {
        return taken
    }
    return taken + [result]
}
