import Testing
@testable import RayoDriver

struct InterruptOwnerTests {
    @Test func `an interrupt is rayo's where no program runs`() {
        let owner = InterruptOwner()
        let isTaken = owner.rayoTakes(2)
        #expect(isTaken)
    }

    @Test func `the first interrupt that comes before the program runs is held for it`() {
        // Interrupt twice as the program starts.
        let owner = InterruptOwner()
        owner.programWillStart()
        let taken = [owner.rayoTakes(2), owner.rayoTakes(3)]
        let isProgram = owner.isProgram

        // The program gets the first once it runs, and only then.
        let held = [owner.programDidStart(), owner.takeBackUnlessStarted()]
        #expect(taken == [false, false])
        #expect(!isProgram)
        #expect(held == [2, nil])
    }

    @Test func `an interrupt is the program's once it runs, even one that rayo hears of after the program's end`() {
        // Interrupt a program that runs.
        let owner = InterruptOwner()
        owner.programWillStart()
        let heldAtStart = owner.programDidStart()
        let isProgram = owner.isProgram
        let isTaken = owner.rayoTakes(2)

        // The terminal sent it to the program too, so nothing is held.
        let heldAtEnd = owner.takeBackUnlessStarted()

        // Another came while the program ran, but its handler runs only now.
        let isLateTaken = owner.rayoTakes(2)
        #expect(isProgram)
        #expect([isTaken, isLateTaken] == [false, false])
        #expect([heldAtStart, heldAtEnd] == [nil, nil])
    }

    @Test func `an interrupt held for a program that never starts is given back`() {
        // Interrupt a start that then fails.
        let owner = InterruptOwner()
        owner.programWillStart()
        _ = owner.rayoTakes(2)
        let held = owner.takeBackUnlessStarted()

        // The next interrupt is `rayo`'s again.
        let isTaken = owner.rayoTakes(3)
        #expect(held == 2)
        #expect(isTaken)
    }
}
