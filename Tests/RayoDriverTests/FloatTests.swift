import Testing

private let modes = [["--debug"], ["--release"]]

/// Functions that give the bits of a float, read where it lies.
private let bits = """
    func bits(_ x: &Float) -> UInt { UInt(unsafe ptr(to: x).cast(to: UInt32.self).pointee) }
    func bits(_ x: &Double) -> UInt { UInt(unsafe ptr(to: x).cast(to: UInt64.self).pointee) }
    """

/// What running `body`, as `main`'s, beside `bits` and `declarations`, prints, in the build `mode` names.
private func output(of body: String, beside declarations: String = "", mode: [String]) -> CommandResult {
    run("func main() {\n\(body)\n}\n\(bits)\n\(declarations)", options: mode)
}

/// A run that ends with 0 and prints `numbers`, one to a line.
private func printing(_ numbers: [UInt]) -> CommandResult {
    CommandResult(exitCode: 0, output: numbers.map { "\($0)\n" }.joined(), errors: "")
}

struct FloatValueTests {
    @Test(arguments: modes)
    func `a literal is rounded once, to its own type`(mode: [String]) {
        // The digits lie just above halfway between two Floats, and rounding to a Double first would lose that.
        let body = """
            let f: Float = 0.1
            print(bits(f))
            let d = 0.1
            print(bits(d))
            let once: Float = 1.00000005960464477540
            print(bits(once))
            let small: Float = 1e-60
            print(bits(small))
            let whole: Float = 16777217
            print(bits(whole))
            let negative: Double = -0
            print(bits(negative))
            """
        #expect(output(of: body, mode: mode) == printing([
            0x3DCC_CCCD, 0x3FB9_9999_9999_999A, 0x3F80_0001, 0, 0x4B80_0000, 0x8000_0000_0000_0000,
        ]))
    }

    @Test(arguments: modes)
    func `a float goes wherever an integer does, and is copied with nothing written`(mode: [String]) {
        let body = """
            var local: Float = 1.5
            let copied = local
            local = 2.5
            print(bits(copied))
            set(mutable local)
            print(bits(local))
            let lent = borrowed(local)
            print(bits(lent))
            let body = Body(speed: local, mass: 3)
            let mass = body.mass
            print(bits(mass))
            var row = [local, body.speed]
            row[1] = 0.25
            for x in &row { print(bits(x)) }
            when Shape.circle(row[1]) {
                .circle(radius) { print(bits(radius)) }
                .square(_, _) {}
            }
            when Shape.square(2, 0.5) {
                .circle(_) {}
                .square(_, side) { print(bits(side)) }
            }
            unsafe {
                let p = ptr(to: mutable local)
                p.pointee = 1
                print(bits(p.pointee))
            }
            """
        let declarations = """
            struct Body(var speed: Float, let mass: Double)
            enum Shape { case circle(Float), square(Int, Double) }
            func set(_ x: mutable &Float) { x = 0.5 }
            func borrowed(_ x: &Float) -> Float { x }
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing([
            0x3FC0_0000, 0x3F00_0000, 0x3F00_0000, 0x4008_0000_0000_0000, 0x3F00_0000, 0x3E80_0000, 0x3E80_0000,
            0x3FE0_0000_0000_0000, 0x3F80_0000,
        ]))
    }

    @Test(arguments: modes)
    func `a call passes many floats beside integers, each where its parameter reads it`(mode: [String]) {
        let body = "print(ninth(1, 2, 3, 4, 5, 6, 7, 8, 9.5, 10))\nprint(ninth(1, 2, 3, 4, 5, 6, 7, 8, 0.5, 10))"
        let declarations = """
            func ninth(
                _ a: Float, _ b: Double, _ c: Int, _ d: Float, _ e: Double,
                _ f: Float, _ g: Float, _ h: Double, _ i: Double, _ j: Float
            ) -> UInt {
                _ = a; _ = b; _ = c; _ = d; _ = e; _ = f; _ = g; _ = h; _ = j
                return bits(i)
            }
            """
        #expect(output(of: body, beside: declarations, mode: mode) == printing([
            0x4023_0000_0000_0000, 0x3FE0_0000_0000_0000,
        ]))
    }
}
