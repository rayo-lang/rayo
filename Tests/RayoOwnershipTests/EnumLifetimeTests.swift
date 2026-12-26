import RayoCheckedModule
import RayoIR
import Testing

/// A selected payload leaves its owner. Ignored fields live until that owner retires.
struct EnumLifetimeTests {
    @Test(arguments: ["consume pair", "make()"])
    func `each path retires the remaining pair and the selected hit once`(subject: consuming String) throws {
        // Check a match that moves one of a Pair's hits out, or neither.
        let declaration = subject == "consume pair" ? "let pair = make()" : ""
        let source = """
            enum Pair { case hits(Hit, Hit) }
            func make() -> Pair { .hits(Hit(damage: 2), Hit(damage: 3)) }
            func main() {
                \(declaration)
                when \(subject) {
                    .hits(first, _) where first.damage > 0 { show(first); return }
                    .hits(_, second) where second.damage > 0 { show(second) }
                    else {}
                }
            }
            """
        let program = try checked(source)
        let main = try #require(program.product.main)
        let body = try #require(program.bodies[main])

        // Gather what each path to a return does with the pair and its hits.
        let paths = Set(pathsToReturn(in: body, from: 0).map { path in
            checkRetirements(on: path.span)
            return transfers(on: path.span, in: body)
        })

        // A named subject moves into the match first, which leaves the local empty.
        let transfer: [Event] = subject == "consume pair" ? [.movePair, .retirePair] : []
        let ignored: [Event] = subject == "consume pair" ? transfer : [.retirePair]
        let hits = EnumCaseID(index: 0, name: "hits")
        #expect(paths == [
            transfer + [.movePart([.payload(hits, 0)]), .retirePair, .retireHit("first")],
            transfer + [.movePart([.payload(hits, 1)]), .retirePair, .retireHit("second")],
            ignored,
        ])
    }

    /// Ownership changes visible on a path through the match, excluding the guard's borrows.
    private enum Event: Hashable {
        case movePair
        case movePart([PlaceStep])
        case retirePair
        case retireHit(String)
    }

    /// Every local in this function has one declaration and no escaping address.
    private func checkRetirements(on path: borrowing Span<Effect>) {
        // Follow which locals are live along the path.
        var declared: Set<Int> = []
        var live: Set<Int> = []
        for index in path.indices {
            switch path[index] {
            case .declare(let local):
                #expect(declared.insert(local.index).inserted)
                live.insert(local.index)
            case .retire(let local):
                #expect(live.remove(local.index) != nil)
            case .move(let place, _):
                #expect(place.local.map { live.contains($0.index) } == true)
            default:
                break
            }
        }

        // Every local has retired at the return.
        #expect(live.isEmpty)
    }

    private func transfers(on path: borrowing Span<Effect>, in body: borrowing IRBody) -> [Event] {
        var events: [Event] = []
        for index in path.indices {
            switch path[index] {
            case .move(let place, _):
                // A guard's result moves between temporaries, and takes nothing from the pair.
                if case .local(let local) = place.root, case .temporary(.scalar) = body.locals[local.index] {
                    break
                }
                events.append(place.steps.isEmpty ? .movePair : .movePart(place.steps))
            case .retire(let local):
                switch body.locals[local.index] {
                // A hidden local holds the pair where the arm takes it.
                case .source(_, .let, .named, _),
                    .temporary(.named):
                    events.append(.retirePair)
                case .source(let name, .ownedPart, _, _):
                    events.append(.retireHit(name))
                default:
                    break
                }
            default:
                break
            }
        }
        return events
    }

    /// Follow both outcomes of each test in this loop-free function.
    private func pathsToReturn(in body: borrowing IRBody, from index: borrowing Int) -> [[Effect]] {
        // A block that returns ends the path.
        let block = body.blocks[index]
        var effects: [Effect] = []
        block.forEachEffect { effects.append($0) }
        if case .return = block.terminator {
            return [effects]
        }

        // Any other goes on along each of its successors.
        return block.terminator.successors.flatMap { next in
            pathsToReturn(in: body, from: next.index).map { effects + $0 }
        }
    }
}
