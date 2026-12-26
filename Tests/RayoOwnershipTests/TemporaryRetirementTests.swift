import Testing

@Suite("What a temporary holds as it retires")
struct TemporaryRetirementTests {
    // Both temporaries of `show` lend their values, and the one of `[2 of Blow]` is copied into each element, so each
    // still holds its value as it retires. `take`, the array and the `return` move theirs out first.
    @Test func `a temporary holds its value as it retires only where nothing took it`() throws {
        let source = """
            func f(_ c: Bool) -> Blow {
                (if c { Blow(damage: 1) } else { Blow(damage: 2) }).show()
                let all: [2 of Blow] = .init(repeating: Blow(damage: 3))
                all[0].show()
                _ = take([Blow(damage: 4), Blow(damage: 5)], if c { Blow(damage: 6) } else { Blow(damage: 7) })
                return if c { Blow(damage: 8) } else { Blow(damage: 9) }
            }
            func main() { f(true).show() }
            func take(_ all: [2 of Blow], _ h: Blow) -> Int { all[0].damage + h.damage }
            struct Blow(var damage: Int) {
                func show() {}
            }
            """
        #expect(try ended("f(_: Bool)", in: source) == """
            func "main.f(_: Bool)"(_: Bool) -> Blow {
              param %0 c: Bool
              let %1 all: [2 of Blow]
              temp %2: Blow
              temp %3: Blow
              temp %4: [2 of Blow]
              temp %5: Blow
              temp %6: Blow
              temp %7: Blow
              temp %8: Blow
            bb0:
              declare %2
              branch read %0, bb1, bb2
            bb1:
              %2 = call "main.Blow(damage: Int)"(1)
              goto bb3
            bb2:
              %2 = call "main.Blow(damage: Int)"(2)
              goto bb3
            bb3:
              begin a0 read %2
              _ = call "main.Blow.show(self: &Blow)"(a0)
              end a0
              retire %2
              declare %1
              declare %3
              %3 = call "main.Blow(damage: Int)"(3)
              %1 = fill 2 of read %3
              retire %3
              begin a1 read %1[0]
              _ = call "main.Blow.show(self: &Blow)"(a1)
              end a1
              retire %1
              declare %4
              declare %5
              %5 = call "main.Blow(damage: Int)"(4)
              declare %6
              %6 = call "main.Blow(damage: Int)"(5)
              %4 = array of Blow(move %5, move %6)
              retire %5
              retire %6
              declare %7
              branch read %0, bb4, bb5
            bb4:
              %7 = call "main.Blow(damage: Int)"(6)
              goto bb6
            bb5:
              %7 = call "main.Blow(damage: Int)"(7)
              goto bb6
            bb6:
              _ = call "main.take(_: [2 of Blow], _: Blow)"(move %4, move %7)
              retire %4
              retire %7
              declare %8
              branch read %0, bb7, bb8
            bb7:
              %8 = call "main.Blow(damage: Int)"(8)
              goto bb9
            bb8:
              %8 = call "main.Blow(damage: Int)"(9)
              goto bb9
            bb9:
              return move %8
            bb10:
              unreachable
            }
            """)
    }
}
