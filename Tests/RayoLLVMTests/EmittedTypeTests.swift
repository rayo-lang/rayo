import LLVM
@testable import RayoLLVM
import Testing

@Suite("The LLVM types a program is emitted with")
struct EmittedTypeTests {
    @Test(arguments: [(256, "i8"), (257, "i16")])
    func `the last case determines the width of a plain enum argument and result`(
        count: consuming Int, width: consuming String,
    ) throws {
        let cases = (0..<count).map { "item\($0)" }.joined(separator: ", ")
        let source = """
            enum Code { case \(cases) }
            func echo(_ code: Code) -> Code { code }
            func main() { _ = echo(Code.item0) }
            """
        let expected = consume width
        try withEmitted(executable(source)) { module in
            let signature = try signature(of: "main.echo(_: Code)", in: module)
            #expect(signature.parameters.map(\.text) == [expected])
            #expect(signature.result.text == expected)
        }
    }

    @Test func `a struct containing a payload enum passes and returns through pointers`() throws {
        let source = """
            enum Mode { case off, on(Int) }
            struct Box(let mode: Mode)
            func echo(_ box: Box) -> Box { consume box }
            func main() { _ = echo(Box(mode: .off)) }
            """
        try withEmitted(executable(source)) { module in
            let signature = try signature(of: "main.echo(_: Box)", in: module)
            #expect(signature.parameters.map(\.text) == ["ptr", "ptr"])
            #expect(signature.result.text == "void")
        }
    }

    @Test func `a plain enum passes and returns as its tag`() throws {
        let source = """
            enum Mode { case easy, hard }
            func echo(_ mode: Mode) -> Mode { mode }
            func main() { _ = echo(Mode.easy) }
            """
        try withEmitted(executable(source)) { module in
            let signature = try signature(of: "main.echo(_: Mode)", in: module)
            #expect(signature.parameters.map(\.text) == ["i8"])
            #expect(signature.result.text == "i8")
        }
    }

    @Test(arguments: [("Int", "if b { n } else { 0 }", "i64"), ("Bool", "if n > 0 { b } else { false }", "i1")])
    func `a function's signature holds its parameters and result in their types`(
        result: String, body: String, resultText: String,
    ) throws {
        // `pick` takes an Int and a Bool, and returns a value of the type `result` names.
        let source = """
            func main() {
                _ = pick(1, true)
            }
            func pick(_ n: Int, _ b: Bool) -> \(result) {
                return \(body)
            }
            """

        // The emitted signature takes an i64 and an i1, and returns the LLVM type of `result`.
        try withEmitted(executable(source)) { module in
            let signature = try signature(of: "main.pick(_: Int, _: Bool)", in: module)
            #expect(signature.parameters.map(\.text) == ["i64", "i1"])
            #expect(signature.result.text == resultText)
        }
    }

    @Test func `a function that returns nothing is declared returning void`() throws {
        try withEmitted(executable("func main() {}")) { module in
            let signature = try signature(of: RuntimeFunction.main.symbol, in: module)
            #expect(signature.parameters.map(\.text) == [])
            #expect(signature.result.text == "void")
        }
    }

    @Test func `each local's slot, a parameter's too, holds the type of its value`() throws {
        // `pick` holds a Bool of its own, and an Int for the value of its `if`, besides its parameters.
        let source = """
            func main() {
                _ = pick(1, true)
            }
            func pick(_ n: Int, _ b: Bool) -> Int {
                let c = !b
                return if c { n } else { 0 }
            }
            """

        // The emitted function allocates a slot of each local's LLVM type, its parameters' first.
        try withEmitted(executable(source)) { module in
            let llvmFunction = try function(named: "main.pick(_: Int, _: Bool)", in: module)
            let slotTypes = instructions(.allocate, in: llvmFunction).map(\.allocatedType?.text)
            #expect(slotTypes == ["i64", "i1", "i1", "i64"])
        }
    }

    @Test func `each local's slot is aligned as its type is, a struct's as its most-aligned field`() throws {
        let source = """
            func main() {
                let b = true
                let p = Pair(flag: b, count: 1)
                let i = p.count
                print(i)
            }
            """

        // The emitted `main` aligns the Bool's slot to 1, and the Pair's and the Int's to 8.
        try withEmitted(executable(source + pair)) { module in
            let slots = instructions(.allocate, in: try function(named: RuntimeFunction.main.symbol, in: module))
            #expect(slots.map(\.alignment) == [1, 8, 8])
        }
    }

    @Test func `a load and a store of a struct are aligned as the struct is`() throws {
        // `main` copies one Pair into another, so it loads the first and stores the second.
        let source = """
            func main() {
                let p = Pair(flag: true, count: 1)
                let q = copy p
                _ = consume q
            }
            """

        // The emitted copy reads and writes 8-byte-aligned memory.
        try withEmitted(executable(source + pair)) { module in
            let llvmMain = try function(named: RuntimeFunction.main.symbol, in: module)
            let loads = instructions(.load, in: llvmMain).filter { $0.anyValue.type.text.hasPrefix("%Pair") }
            let stores = instructions(.store, in: llvmMain).filter { $0.operand(at: 0).type.text.hasPrefix("%Pair") }
            #expect(loads.map(\.alignment) == [8])
            #expect(stores.map(\.alignment) == [8])
        }
    }

    @Test func `a struct is built in its place, each field stored in the element its layout puts it in`() throws {
        // `main` makes a Pair of its Bool and its Int, which the Pair declares in that order.
        let source = """
            func main() {
                let b = true
                let n = 2
                let p = Pair(flag: b, count: n)
                print(p.count)
            }
            """

        // The Bool goes in the second element and the Int in the first, each stored in the Pair's slot.
        try withEmitted(executable(source + pair)) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  %3 = getelementptr inbounds nuw %Pair, ptr %2, i32 0, i32 1
                  %4 = load i1, ptr %0, align 1
                  store i1 %4, ptr %3, align 1
                  %5 = getelementptr inbounds nuw %Pair, ptr %2, i32 0, i32 0
                  %6 = load i64, ptr %1, align 8
                  store i64 %6, ptr %5, align 8
                """))
        }
    }

    @Test func `an array is built in its place, each element stored at its index`() throws {
        // `main` makes an array of its Int and a 7.
        let source = """
            func main() {
                let i = 3
                let a = [i, 7]
                print(a[1])
            }
            """

        // The Int goes in the first element, and the 7 in the second, an Int's size after it.
        try withEmitted(executable(source)) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  %2 = getelementptr inbounds i64, ptr %1, i64 0
                  %3 = load i64, ptr %0, align 8
                  store i64 %3, ptr %2, align 8
                  %4 = getelementptr inbounds i64, ptr %1, i64 1
                  store i64 7, ptr %4, align 8
                """))
        }
    }

    @Test func `a filled array is built by a loop copying its value into each element, in a release build`() throws {
        // `main` fills an array of a hundred thousand elements with its Int.
        let source = """
            func main() {
                let i = 3
                let a: [100000 of Int] = .init(repeating: i)
                print(a[99999])
            }
            """

        // The loop counts the elements from 0, in a slot that a release build marks as living only while it runs,
        // and stops at the count, once it has stored the Int in each.
        try withEmitted(executable(source), in: .release) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  call void @llvm.lifetime.start.p0(ptr %2)
                  store i64 0, ptr %2, align 8
                  br label %fill.header

                fill.header:                                      ; preds = %fill.body, %bb0
                  %3 = load i64, ptr %2, align 8
                  %4 = icmp uge i64 %3, 100000
                  br i1 %4, label %fill.end, label %fill.body

                fill.body:                                        ; preds = %fill.header
                  %5 = getelementptr inbounds i64, ptr %1, i64 %3
                  %6 = load i64, ptr %0, align 8
                  store i64 %6, ptr %5, align 8
                  %7 = add i64 %3, 1
                  store i64 %7, ptr %2, align 8
                  br label %fill.header

                fill.end:                                         ; preds = %fill.header
                  call void @llvm.lifetime.end.p0(ptr %2)
                """))
        }
    }

    @Test func `a field is read from the element that its struct's layout puts it in, aligned as its type is`() throws {
        // `main` reads the Pair's Bool, which it declares first.
        let source = """
            func main() {
                let p = Pair(flag: true, count: 1)
                print(p.flag)
            }
            """

        // The read loads one byte from the Pair's second element.
        try withEmitted(executable(source + pair)) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  %3 = getelementptr inbounds nuw %Pair, ptr %0, i32 0, i32 1
                  %4 = load i1, ptr %3, align 1
                """))
        }
    }

    @Test func `a field inside a field is read by stepping into each struct's element that holds the next`() throws {
        // `main` reads the Bool of the Pair that a Holder declares second.
        let source = """
            func main() {
                let h = Holder(flag: true, pair: Pair(flag: false, count: 3))
                print(h.pair.flag)
            }
            """

        // The Holder lays its Pair out first, and the Pair its Bool second, so the read steps into the first element
        // of the one and the second of the other.
        try withEmitted(executable(source + pair + holder)) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  %7 = getelementptr inbounds nuw %Holder, ptr %0, i32 0, i32 0
                  %8 = getelementptr inbounds nuw %Pair, ptr %7, i32 0, i32 1
                  %9 = load i1, ptr %8, align 1
                """))
        }
    }

    @Test func `a field is stored in the element that its struct's layout puts it in, aligned as its type is`() throws {
        // `main` stores its Bool in the Pair's Bool, which the Pair declares first.
        let source = """
            func main() {
                var p = Pair(flag: false, count: 1)
                let b = true
                p.flag = b
                print(p.flag)
                print(p.count)
            }
            """

        // The store writes one byte to the Pair's second element.
        try withEmitted(executable(source + pair)) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  %4 = getelementptr inbounds nuw %Pair, ptr %0, i32 0, i32 1
                  %5 = load i1, ptr %1, align 1
                  store i1 %5, ptr %4, align 1
                """))
        }
    }

    @Test func `a field inside a field is stored by stepping into each struct's element that holds the next`() throws {
        // `main` stores its Int in the Int of the Pair that a Holder declares second.
        let source = """
            func main() {
                var h = Holder(flag: true, pair: Pair(flag: false, count: 3))
                let n = 2
                h.pair.count = n
                print(h.pair.count)
                print(h.flag)
            }
            """

        // The Holder lays its Pair out first, and the Pair its Int first too, so the store steps into the first
        // element of each.
        try withEmitted(executable(source + pair + holder)) { module in
            let text = try function(named: RuntimeFunction.main.symbol, in: module).text
            #expect(text.contains("""
                  %8 = getelementptr inbounds nuw %Holder, ptr %0, i32 0, i32 0
                  %9 = getelementptr inbounds nuw %Pair, ptr %8, i32 0, i32 0
                  %10 = load i64, ptr %1, align 8
                  store i64 %10, ptr %9, align 8
                """))
        }
    }

    /// A struct of a Bool and an Int, which lies as the Int, then the Bool, then 7 bytes of padding.
    private let pair = """

        struct Pair(var flag: Bool, var count: Int)
        """

    /// A struct of a Bool and a Pair, which lies as the Pair, then the Bool.
    private let holder = """

        struct Holder(var flag: Bool, var pair: Pair)
        """

    /// The type of the function named `name` in `module`: its parameters and its result.
    private func signature(of name: String, in module: borrowing Module) throws -> FunctionType {
        try function(named: name, in: module).type
    }
}
