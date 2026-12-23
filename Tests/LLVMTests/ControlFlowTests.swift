import LLVM
import Testing

struct ControlFlowTests {
    @Test func `a branch goes on to a block, or to one of two on an i1`() throws {
        // Branch to one of two blocks on the function's parameter.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.context.voidType, taking: [bench.bool])
        let then = bench.context.appendBlock(named: "then", to: function)
        let otherwise = bench.context.appendBlock(named: "otherwise", to: function)
        let condition = try #require(Condition(function.parameter(at: 0)))
        bench.builder.branch(if: condition, then: then, else: otherwise)

        // Go on from the first of them to the second, which ends the function.
        bench.builder.position(atEndOf: then)
        bench.builder.branch(to: otherwise)
        bench.builder.position(atEndOf: otherwise)
        bench.builder.unreachable()

        // The first two blocks end in their branches, and the last in `unreachable`.
        try bench.module.verify()
        #expect(function.text == """
            define void @f(i1 %0) {
            entry:
              br i1 %0, label %then, label %otherwise

            then:                                             ; preds = %entry
              br label %otherwise

            otherwise:                                        ; preds = %then, %entry
              unreachable
            }

            """)
    }
}
