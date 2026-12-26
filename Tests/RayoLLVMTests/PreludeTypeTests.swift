import RayoLoweringTestSupport
import RayoOwnership
@testable import RayoLLVM
import Testing

/// Declarations of a prelude that has types of its own: a struct with a method and a static function, and an enum.
private let prelude = """
    struct Token(var value: Int, var kind: Kind) {
        static func made(_ value: Int) -> Token { Token(value: value, kind: .word) }
        func doubled() { self.value * 2 }
    }
    enum Kind { case word, number }
    func show(_ token: &Token) {
        print(token.value)
    }
    func showInStd() {
        let token = Token.made(40)
        show(token)
    }
    """

@Suite("Running a program that uses the prelude's types")
struct PreludeTypeTests {
    @Test func `a symbol spells each type by the module that declares it`() throws {
        // Both structs are their modules' first type.
        let source = """
            func main() {
                let token = Token.made(3)
                let entry = Entry(id: 1)
                use(&token, &entry)
                print(token.doubled())
            }
            struct Entry(var id: Int)
            func use(_ token: &Token, _ entry: &Entry) {
                print(token.value + entry.id)
            }
            """
        let program = try executable(source, preludeAdding: prelude)

        // The emitted functions name std for its type, in a parameter and as a method's owner.
        let used = try symbol(of: "main.use(_: &Token, _: &Entry)", in: program.ir)
        #expect(used == ".Y4mainF3use0RN3std5TokenE0RNB_5EntryEE")
        let method = try symbol(of: "std.Token.doubled(self: &Token)", in: program.ir)
        #expect(method == ".YN3std5TokenEM7doubled4selfRB_E")
        #expect(try run(program) == .init(printed: "4\n6\n"))
    }

    @Test func `a program's struct stays apart from the prelude's struct of its name`() throws {
        // The program's `Token` is smaller than std's, and its `show` overloads std's, which takes std's `Token`.
        let source = """
            func main() {
                let token = Token(name: 7)
                show(token)
                showInStd()
            }
            struct Token(var name: Int)
            func show(_ token: &Token) {
                print(token.name)
            }
            """
        let program = try executable(source, preludeAdding: prelude)

        // Each module's `show` takes its own module's struct.
        #expect(try symbol(of: "main.show(_: &Token)", in: program.ir) == ".Y4mainF4show0RNB_5TokenEE")
        #expect(try symbol(of: "std.show(_: &Token)", in: program.ir) == ".Y3stdF4show0RNB_5TokenEE")
        #expect(try run(program) == .init(printed: "7\n40\n"))
    }
}
