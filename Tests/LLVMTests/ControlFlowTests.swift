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

    @Test func `a merge gives the value that belongs to the block the code came from`() throws {
        // Go on from the first block to the last, either straight there or through another.
        let bench = Workbench()
        let function = bench.function(named: "f", returning: bench.int64, taking: [bench.bool, bench.int64])
        let entry = bench.builder.insertionBlock
        let then = bench.context.appendBlock(named: "then", to: function)
        let last = bench.context.appendBlock(named: "last", to: function)
        let condition = try #require(Condition(function.parameter(at: 0)))
        bench.builder.branch(if: condition, then: then, else: last)
        bench.builder.position(atEndOf: then)
        bench.builder.branch(to: last)

        // Return 7 or the parameter, as the way there says.
        bench.builder.position(atEndOf: last)
        let seven = bench.int64.constant(7).anyValue
        bench.builder.return(bench.builder.merge([(seven, from: then), (function.parameter(at: 1), from: entry)]))

        try bench.module.verify()
        #expect(function.text.contains("""
              %2 = phi i64 [ 7, %then ], [ %1, %entry ]
              ret i64 %2
            """))
    }
}
