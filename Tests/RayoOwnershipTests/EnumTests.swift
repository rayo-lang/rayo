import Testing

struct EnumTests {
    @Test func `a consuming match reports a borrowed parameter once across all arms`() throws {
        let source = """
            enum Mode { case off, on(Int) }
            func main() {
                let m = Mode.on(3)
                show(m)
            }
            func show(_ m: &Mode) {
                when consume m {
                    .off {}
                    .on(n) { _ = n }
                }
            }
            """
        let issues = try errors(in: source)
        #expect(issues.count == 1)
        #expect(issues.first?.contains("can't move the borrowed parameter 'm'") == true)
    }
}
