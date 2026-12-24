internal import Synchronization

/// Whose an interrupt from the terminal is: `rayo`'s, which stops for it, or the user's program's once that runs
/// attached to the terminal. One that comes as the program starts is held for it, since it may not be there yet. The
/// program's stay its own after its end, since `rayo` may hear only then of one that came before.
///
/// A signal's handler asks for the owner, so all of it is one atomic value.
struct InterruptOwner: ~Copyable {
    /// The owner, or the number of the held interrupt, which is above both others.
    private let state = Atomic<Int32>(Self.rayo)

    /// Interrupts are `rayo`'s.
    private static let rayo: Int32 = 0
    /// Interrupts are the program's, which has started.
    private static let program: Int32 = -1
    /// The program is about to start, and no interrupt has come since.
    private static let starting: Int32 = -2

    /// Whether the program has started, so that interrupts are its own.
    var isProgram: Bool {
        state.load(ordering: .sequentiallyConsistent) == Self.program
    }

    /// Holds the first interrupt that comes from now on for the program, which is about to start.
    func programWillStart() {
        state.store(Self.starting, ordering: .sequentiallyConsistent)
    }

    /// Leaves interrupts to the program, which runs now, and returns the one held for it, or nil where none came.
    func programDidStart() -> Int32? {
        exchange(for: Self.program)
    }

    /// Makes interrupts `rayo`'s again where the program never started, and returns one held for it, or nil where
    /// there is none. A program that started keeps them.
    func takeBackUnlessStarted() -> Int32? {
        // Leave them to a program that started.
        guard !isProgram else {
            return nil
        }

        // Take them from one that never will.
        return exchange(for: Self.rayo)
    }

    /// Whether `rayo` is to stop for the interrupt `number`, which came just now. Holds it where the program is
    /// starting. A signal's handler may call this.
    func rayoTakes(_ number: consuming Int32) -> Bool {
        let (_, owner) = state.compareExchange(
            expected: Self.starting,
            desired: number,
            ordering: .sequentiallyConsistent,
        )
        return owner == Self.rayo
    }

    /// Replaces the owner with `owner`, and returns the interrupt that was held, or nil where none was.
    private func exchange(for owner: consuming Int32) -> Int32? {
        let held = state.exchange(owner, ordering: .sequentiallyConsistent)
        return held > 0 ? held : nil
    }
}
