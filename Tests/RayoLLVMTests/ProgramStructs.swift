/// The structs the programs that the tests run build: a Pair of two Ints, which passes and returns as its two scalars;
/// a Trio of two Ints and a Bool, which is large, so it passes as a pointer and returns through a slot; and a Box of a
/// Pair and three Ints, whose fields lead to places of several steps. A program declares them after its functions, so
/// they move none of its lines.
let programStructs = """

    struct Pair(var a: Int, var b: Int)
    struct Trio(var a: Int, var b: Int, var c: Bool)
    struct Box(var pair: Pair, var items: [3 of Int])
    """
