@testable import RayoCompiler
import Testing

struct ThreadTests {
    @Test func `the worker finishes using borrowed state before run returns`() {
        // Give the worker a caller-owned value and a stack size in bytes.
        var values = [1, 2]
        let count = Thread.run(stackSize: 1 << 20) {
            values.append(3)
            return values.count
        }

        // The caller can read the updated state as soon as it receives the result.
        #expect(count == 3)
        #expect(values == [1, 2, 3])
    }

    @Test(arguments: [0, -1])
    func `invalid stack sizes leave the work unstarted`(size: Int) {
        let result = Thread.run(stackSize: size) {
            Issue.record("the worker started with an invalid stack size")
            return 1
        }
        #expect(result == nil)
    }
}
