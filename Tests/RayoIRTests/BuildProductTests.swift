import RayoIR
import RayoLoweringTestSupport
import Testing

struct BuildProductTests {
    @Test func `only an executable exposes the module entry point to the runtime`() throws {
        // Wrap the same IR in each product to isolate the runtime entry point policy.
        let module = try lowered("func main() {}")
        let main = try #require(module.main)
        let executable = BuildProduct.executable(module)
        let library = BuildProduct.library(module)

        // Selecting a product preserves the module.
        #expect(executable.module == module)
        #expect(library.module == module)
        #expect(executable.main == main)
        #expect(library.main == nil)
    }
}
