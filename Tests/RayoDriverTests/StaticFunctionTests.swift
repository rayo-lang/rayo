import Testing
import RayoDriver

struct StaticFunctionTests {
    @Test(arguments: [["--debug"], ["--release"]])
    func `static functions make values through 'Self' and call one another, in debug and in release`(
        mode: [String],
    ) {
        // `make()` names a program's function, a static function of `Enemy` and one of `Item`, and each call reaches
        // the one its place or its type gives.
        let source = """
            func main() {
                let boss = Enemy.boss(hp: 300)
                print(boss.hp)
                print(Enemy.grunt().hp)
                print(Enemy.make().hp)
                print(Item.make().weight)
                print(make())
                print(Enemy.total())
            }
            func make() -> Int { 7 }
            struct Enemy(var hp: Int) {
                static func grunt() -> Self { Self(hp: 10) }
                static func boss(hp: Int) -> Enemy { Enemy(hp: copy hp) }
                static func make() -> Self { Self.boss(hp: 50) }
                static func total() -> Int { grunt().hp + Enemy.make().hp + make().hp }
            }
            struct Item(let weight: Int) {
                static func make() -> Item { Item(weight: 3) }
            }
            """
        #expect(run(source, options: mode) == CommandResult(
            exitCode: 0, output: "300\n10\n50\n3\n7\n110\n", errors: "",
        ))
    }
}
