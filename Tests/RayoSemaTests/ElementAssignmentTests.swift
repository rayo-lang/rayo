import Testing

/// A struct that holds arrays, in a `var` field and in a `let` one, and functions that make an array and borrow an
/// Int, which the bodies below use.
private let declarations = """
    struct Enemy(var slots: [2 of Int], let fixed: [2 of Int])
    func made() -> [2 of Int] { [1, 2] }
    func take(_ n: Int) {}
    """

/// The errors that `body`, as the body of a function that borrows the array `p`, reports, each as its position, code
/// and message. The body starts on line 3.
private func errorLines(_ body: borrowing String) -> [String] {
    diagnostics("func main() {}\nfunc f(_ p: &[2 of Int]) {\n\(body)\n}\n\(declarations)").map(\.description)
}

/// The error at an assignment into an element of the borrowed array `p`, which starts the body's first line.
private let borrowedArray =
    "3:1: error[E0230]: 'p' is a '&[2 of Int]' parameter, so it can't change; take it as 'mutable &[2 of Int]'"

struct ElementAssignmentTests {
    @Test(arguments: [
        "var a = [1, 2]\na[0] = 3\na[1] += a[0]\ntake(a[1])",
        "var a = [1, 2]\nlet i: UInt = 1\na[i] = 3\na[i - 1] -= 1\ntake(a[0] + a[i])",
        "var e = Enemy(slots: [1, 2], fixed: [3, 4])\ne.slots[1] = 5\ne.slots[0] *= 2\ntake(e.slots[0] + e.slots[1])",
        "var grid = [[1, 2], [3, 4]]\ngrid[1][0] = 5\ngrid[0] = [6, 7]\ntake(grid[0][1] + grid[1][0] + grid[1][1])",
    ])
    func `an element of a 'var' place is assigned a value of its type`(body: borrowing String) {
        #expect(errorLines(body) == [])
    }

    @Test(arguments: [
        ("let a = [1, 2]\na[0] = 3", "4:1: error[E0251]: 'a' is a 'let', so its fields and elements can't change"),
        (
            "let a = [[1, 2]]\na[0][1] += 3",
            "4:1: error[E0251]: 'a' is a 'let', so its fields and elements can't change",
        ),
        (
            "var e = Enemy(slots: [1, 2], fixed: [3, 4])\ne.fixed[0] = 1",
            "4:3: error[E0252]: 'fixed' is a 'let' field, so it can't change",
        ),
        ("p[0] = 1", borrowedArray),
        ("p[1] -= 1", borrowedArray),
        ("made()[0] = 1", changedTemporary("made()", at: "3:1")),
    ])
    func `an element is assigned only where a field would be`(body: borrowing String, expected: borrowing String) {
        #expect(errorLines(body) == [copy expected])
    }

    @Test func `an index past the end of an array in a 'let' field is reported with the change of the field`() {
        let body = "var e = Enemy(slots: [1, 2], fixed: [3, 4])\ne.fixed[2] = 1"
        #expect(errorLines(body) == [
            "4:3: error[E0252]: 'fixed' is a 'let' field, so it can't change",
            "4:9: error[E0274]: index 2 is out of range for a [2 of Int]",
        ])
    }

    @Test func `an index of the wrong type is reported alone, whatever holds the array`() {
        for target in ["e.slots[true]", "e.fixed[true]"] {
            let errors = errorLines("var e = Enemy(slots: [1, 2], fixed: [3, 4])\n\(target) = 1")
            #expect(errors == ["4:9: error[E0272]: an index needs a UInt, found Bool"])
        }
    }
}
