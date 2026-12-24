import Testing
import RayoDiagnostics

/// The diagnostics that `body`, as `main`'s body, reports, each as its description followed by its notes. The body
/// starts on the source's second line.
private func reports(ofMain body: borrowing String) -> [String] {
    diagnostics("func main() {\n\(body)\n}").flatMap { [$0.description] + $0.notes.map(\.description) }
}

struct BorrowTests {
    // A place written without its `&` is reported, and still borrowed, so a change of it while the `ref let` is used
    // is reported too.
    @Test func `a 'ref let' given a place without '&' borrows it all the same`() {
        #expect(reports(ofMain: "    var a = 1\n    ref let b = a\n    a = 5\n    print(b)") == [
            "3:17: error[E0287]: a 'ref let' takes a reference; write '&a'",
            "4:5: error[E0313]: 'a' can't change while 'a' is borrowed", "3:17: note: borrowed here",
        ])
    }

    // The parser goes as deep as the chain does, so the source needs the stack that the pipeline runs on.
    @Test(.timeLimit(.minutes(1)))
    func `a long chain of branches that each borrow a place is checked within a minute`() {
        // Each branch borrows `x` anew, and `r` keeps every one of the borrows live until its last use.
        let branches = (0..<800).map { "if n == \($0) { &x } else " }.joined()
        let body = "    let n = 3\n    let x = 1\n    ref let r = \(branches){ &x }\n    print(r)"
        #expect(reports(ofMain: body) == [])
    }
}
