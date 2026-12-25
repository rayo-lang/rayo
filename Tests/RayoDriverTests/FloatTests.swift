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

/// A run that ends with 0 and prints `lines`.
private func printing(_ lines: [String]) -> CommandResult {
    CommandResult(exitCode: 0, output: lines.map { "\($0)\n" }.joined(), errors: "")
}

struct FloatOperationTests {
    @Test(arguments: modes)
    func `arithmetic rounds each operation to its type, in the order the source writes it`(mode: [String]) {
        let body = """
            var a = 0.1
            let b = 0.2
            let c = 0.3
            print((a + b) + c == a + (b + c))
            var big: Float = 16777216
            let one: Float = 1
            print(big + one == big)
            let x = 134217729.0 / 134217728.0
            let y = 67108865.0 / 67108864.0
            print(x * x - y == 0)
            a += b
            a *= c
            a -= b
            a /= c
            print(bits(a))
            big /= 3
            print(bits(big))
            """
        #expect(output(of: body, mode: mode) == printing([
            "false", "true", "true", "\(0xBFD7_7777_7777_7778 as UInt)", "\(0x4AAA_AAAB)",
        ]))
    }

    @Test(arguments: modes)
    func `dividing by 0 gives an infinity or a NaN, and doesn't panic`(mode: [String]) {
        let body = """
            let zero = 0.0
            let one = 1.0
            let infinity = one / zero
            print(infinity > 1e308)
            print(one / -zero < 0)
            print(-zero == zero)
            let nan = zero / zero
            print(nan == nan)
            print(nan < one)
            print(nan <= nan)
            print(nan > one)
            print(nan >= nan)
            print(nan != nan)
            print(one != one)
            print(infinity == infinity)
            """
        #expect(output(of: body, mode: mode) == printing([
            "true", "true", "true", "false", "false", "false", "false", "false", "true", "false", "true",
        ]))
    }

    @Test(arguments: modes)
    func `the orderings of two floats are those of their values`(mode: [String]) {
        let body = """
            let low: Float = -1.5
            let high: Float = 0.25
            print(low < high)
            print(high < low)
            print(low <= low)
            print(low > high)
            print(high > low)
            print(high >= high)
            print(low >= high)
            print(-low > high)
            """
        #expect(output(of: body, mode: mode) == printing([
            "true", "false", "true", "false", "true", "true", "false", "true",
        ]))
    }

    @Test(arguments: modes)
    func `a subnormal isn't flushed to 0`(mode: [String]) {
        let body = """
            let least: Float = 1.1754943508222875e-38
            let half = least / 2
            print(half > 0)
            print(half * 2 == least)
            print(bits(half))
            let leastDouble = 2.2250738585072014e-308
            let halfDouble = leastDouble / 2
            print(halfDouble > 0)
            print(halfDouble * 2 == leastDouble)
            """
        #expect(output(of: body, mode: mode) == printing(["true", "true", "\(0x0040_0000)", "true", "true"]))
    }

    @Test(arguments: modes, [
        ("Float", [0x3F6C_1ACF, 0x3F5C_76C7]),
        ("Double", [0x3FE7_5112_7A3A_DDBE, 0x3FEB_8ED8_EC03_1462]),
    ] as [(String, [UInt])])
    func `a chain of operations gives the recorded bits, on every platform`(
        mode: [String],
        recorded: (type: String, bits: [UInt]),
    ) {
        // 'x' is chaotic, so an operation that rounded otherwise would change every bit after it. The bits were worked
        // out apart from this compiler, by rounding each operation to its type.
        let type = recorded.type
        let body = """
            var x: \(type) = 0.1
            var y: \(type) = 1
            let a: \(type) = 3.7
            let c: \(type) = 0.3
            for _ in 0..<100 {
                x = a * x * (1 - x)
                y = (y - x * y) + x / (y + c)
            }
            print(bits(x))
            print(bits(y))
            """
        #expect(output(of: body, mode: mode) == printing(recorded.bits))
    }
}

struct FloatConversionTests {
    @Test(arguments: modes)
    func `an integer converts to the nearest float, or to the even one of two as near`(mode: [String]) {
        let body = """
            let n = 16777217
            let down = Float(n)
            print(bits(down))
            let up = Float(n + 2)
            print(bits(up))
            let greatest: UInt = 18446744073709551615
            let rounded = Float(greatest)
            print(bits(rounded))
            let negative: Int8 = -128
            let exact = Double(negative)
            print(bits(exact))
            let wide: Int64 = 9007199254740993
            let even = Double(wide)
            print(bits(even))
            """
        #expect(output(of: body, mode: mode) == printing([
            0x4B80_0000, 0x4B80_0002, 0x5F80_0000, 0xC060_0000_0000_0000, 0x4340_0000_0000_0000,
        ]))
    }

    @Test(arguments: modes)
    func `a Double keeps a Float's value, and a Float rounds a Double's, to an infinity past it`(mode: [String]) {
        let body = """
            let f: Float = 0.1
            let kept = Double(f)
            print(bits(kept))
            let d = 0.1
            let rounded = Float(d)
            print(bits(rounded))
            let large = 1e39
            let infinity = Float(large)
            print(bits(infinity))
            let negative = Float(-large)
            print(bits(negative))
            """
        #expect(output(of: body, mode: mode) == printing([
            0x3FB9_9999_A000_0000, 0x3DCC_CCCD, 0x7F80_0000, 0xFF80_0000,
        ]))
    }

    @Test(arguments: modes)
    func `a float converts to an integer by rounding toward zero`(mode: [String]) {
        let body = """
            let x = -2.9
            print(Int(x))
            let small = -0.4
            print(UInt(small))
            let byte: Float = 255.9
            print(UInt(UInt8(byte)))
            let low = -128.9
            print(Int(Int8(low)))
            print(Int(Float(7)) + Int(Double(8)))
            """
        #expect(output(of: body, mode: mode) == printing(["-2", "0", "255", "-128", "15"]))
    }

    @Test(arguments: [
        ("256.0", "UInt8", "out of range"), ("-129.0", "Int8", "out of range"), ("one / zero", "Int", "out of range"),
        ("-one / zero", "Int", "out of range"), ("9223372036854775808.0", "Int", "out of range"),
        ("-1.0", "UInt", "out of range"), ("zero / zero", "Int", "of NaN"), ("-(zero / zero)", "UInt8", "of NaN"),
    ], modes)
    func `a float that converts to no integer panics at the conversion's line, in every build`(
        conversion: (value: String, type: String, reason: String),
        mode: [String],
    ) {
        let source = """
            func main() {
                let zero = 0.0
                let one = zero + 1
                let x = zero + (\(conversion.value))
                let n = \(conversion.type)(x)
                if n > 0 { print(one > zero) }
            }
            """
        let result = run(source, options: mode)
        #expect(panic(in: result) == Panic(reason: "float to integer conversion \(conversion.reason)"))
        #expect(result.errors.hasPrefix("main.rayo:5:13: "))
    }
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
