import RayoCheckedProgram
import RayoIR
import RayoLoweringTestSupport
import RayoSource

/// The IR of a program whose `main` assigns its Int `x` and lends it to `show`, which borrows it, and the statements
/// that lend it, from which a test builds `main`'s blocks. Lowering begins each access just before the call it is
/// lent to, and leaves its end, and each local's retirement, to the ownership stage, which this target doesn't run. So
/// no source lowers to blocks that end an access, or that break a rule of where accesses begin and end.
struct LendingMain {
    /// `main`'s local `x`.
    let x = LocalID(index: 0)
    private let program: IRProgram
    /// The statements that declare `x` and assign it, which every test's first block runs first.
    private let assigning: [Statement]
    /// What the access that `main` lends `show` does, and to which place.
    private let access: Access
    /// The function `show`, and where `main` calls it.
    private let show: (callee: Callee, range: SourceRange)

    init() throws {
        program = try lowered("func show(_ n: &Int) {}\nfunc main() {\n    let x = 1\n    show(x)\n}")
        let statements = try program.body(of: "main.main()").blocks[0].statements
        guard statements.count == 4, case .begin(_, let access) = statements[2],
              case .compute(nil, .call(let callee, _), let range) = statements[3]
        else { throw MissingPart.call }
        assigning = Array(statements.prefix(2))
        self.access = access
        show = (callee, range)
    }

    /// Begins the access numbered `index`, which reads `x`.
    func begin(_ index: Int) -> Statement {
        .begin(AccessID(index: index), access)
    }

    /// Lends `show` the access numbered `index`.
    func lend(_ index: Int) -> Statement {
        let call = Rvalue.call(show.callee, arguments: [.access(AccessID(index: index))])
        return .compute(destination: nil, value: call, range: show.range)
    }

    /// Ends the life of `x`.
    var retire: Statement {
        .retire(x)
    }

    /// Ends the access numbered `index`.
    func end(_ index: Int) -> Statement {
        .end(AccessID(index: index))
    }

    /// Makes `x` depend on the access numbered `index`.
    func depend(on index: Int) -> Statement {
        .depend(Place(root: .local(x)), on: AccessID(index: index))
    }

    /// The program, with `main`'s blocks replaced by `blocks`. The first block declares `x` and assigns it first.
    func running(_ blocks: [BasicBlock]) throws -> IRProgram {
        var blocks = blocks
        blocks[0].statements.insert(contentsOf: assigning, at: 0)
        var program = program
        try program.changeBody(of: "main.main()") { $0.blocks = blocks }
        return program
    }
}

/// A block that runs `statements`, then ends in `terminator`.
func block(_ statements: Statement..., then terminator: Terminator) -> BasicBlock {
    BasicBlock(statements: statements, terminator: terminator)
}

extension BlockID {
    /// The block at `index`, which the IR's text names `bb` and the index, as in `bb1`.
    static func bb(_ index: Int) -> BlockID {
        BlockID(index: index)
    }
}

extension Terminator {
    /// A branch on the constant `true`. The paths through a body take either block, whatever the condition.
    static func branch(to then: BlockID, or otherwise: BlockID) -> Terminator {
        .branch(.constant(.bool(true)), then: then, otherwise: otherwise)
    }
}
