import RayoCheckedModule
import RayoDiagnostics
@testable import RayoSema
import Testing

/// The table of the types that the tests give positions.
private let types = TypeTable(structs: [
    StructType(name: "Enemy", fields: []),
    StructType(name: "Ticket", fields: [], optsOutOfCopying: true),
])

/// A struct's type, which isn't implicitly copyable.
private let enemy = RayoType.named(.structure(StructID(module: .main, index: 0, name: "Enemy")))

/// An array's type, which isn't implicitly copyable either.
private let pair = RayoType.array(count: 2, element: .int)

/// A type whose values are never copied.
private let ticket = RayoType.named(.structure(StructID(module: .main, index: 1, name: "Ticket")))

/// The place `boss`, of `type`, which `holder` holds, as a position is given it.
private func boss(
    _ type: consuming RayoType,
    in holder: consuming MoveSource.Holder = .local(.let),
    liesInElement: consuming Bool = false,
    holdsEnum: consuming Bool = false,
) -> GivenPlace {
    let typeName = TypeName(stringLiteral: "\(type)")
    return GivenPlace(
        copyability: types.copyability(of: type),
        holdsEnum: holdsEnum,
        source: MoveSource(holder: holder, enteredTypes: liesInElement ? [pair] : [], among: types),
        spelling: { "boss" },
        typeName: { typeName },
    )
}

/// The argument of a parameter of `convention`, which `kind` declares, of a function the call names `keep`. The flag
/// says whether another function of that name, which the call's arguments fit, borrows the argument.
private func argument(
    _ convention: consuming ParameterConvention,
    of kind: consuming ParameterKind = .function,
    lendable: consuming Bool = false,
) -> Position {
    .argument(
        ArgumentParameter(
            callee: "keep",
            convention: convention,
            kind: kind,
            lentTemporary: .unsupported,
            isBorrowedByOverload: lendable,
        ),
    )
}

/// What `position` does with a value that no local holds, which lies in the temporary `makeBoss()`.
private func takingValue(by position: Position) -> ValueTaking {
    position.takingValue(heldBy: { "makeBoss()" })
}

/// Every position: the argument of each kind of parameter with each convention, and each other case once for each
/// payload it takes.
private let everyPosition: [Position] = ParameterKind.allCases.flatMap { kind in
    ParameterConvention.allCases.map { argument($0, of: kind) }
} + [
    .consumedReceiver,
    .ownerDeclaration(keyword: "let"),
    .ownerDeclaration(keyword: "var"),
    .referenceDeclaration,
    .mutableReferenceDeclaration,
    .unnamedDeclaration,
    .assignment,
    .drop,
    .returned,
    .arrayElement,
    .statement,
    .operand,
    .matchSubject(.none),
    .matchSubject(.shared),
    .matchSubject(.mutable),
    .loopSubject(.none),
    .loopSubject(.shared),
    .loopSubject(.mutable),
]

/// A position's case, without its payload. The switch names every case of `Position`, so a case added to it fails to
/// compile here until it is named, and a test then checks that `everyPosition` lists it.
private enum PositionCase: CaseIterable {
    case argument
    case consumedReceiver
    case ownerDeclaration
    case referenceDeclaration
    case mutableReferenceDeclaration
    case unnamedDeclaration
    case assignment
    case drop
    case returned
    case arrayElement
    case statement
    case operand
    case matchSubject
    case loopSubject

    init(_ position: Position) {
        self = switch position {
        case .argument:
            .argument
        case .consumedReceiver:
            .consumedReceiver
        case .ownerDeclaration:
            .ownerDeclaration
        case .referenceDeclaration:
            .referenceDeclaration
        case .mutableReferenceDeclaration:
            .mutableReferenceDeclaration
        case .unnamedDeclaration:
            .unnamedDeclaration
        case .assignment:
            .assignment
        case .drop:
            .drop
        case .returned:
            .returned
        case .arrayElement:
            .arrayElement
        case .statement:
            .statement
        case .operand:
            .operand
        case .matchSubject:
            .matchSubject
        case .loopSubject:
            .loopSubject
        }
    }
}

@Suite struct `Every position` {
    @Test func `is among those the tests give a place to`() {
        #expect(Set(everyPosition.map(PositionCase.init)) == Set(PositionCase.allCases))
    }
}

@Suite struct `A place of an implicitly copyable type` {
    @Test(arguments: [
        argument(.owned), argument(.owned, of: .repeatedElement), .consumedReceiver,
        .ownerDeclaration(keyword: "let"), .ownerDeclaration(keyword: "var"), .unnamedDeclaration, .assignment, .drop,
        .returned, .arrayElement, .statement, .operand, .matchSubject(.shared),
    ] as [Position])
    func `is copied where a position takes or reads its value`(_ position: Position) {
        #expect(position.taking(boss(.int)) == PlaceTaking(use: .copy))
        #expect(position.taking(boss(.bool, in: .local(.parameter(.borrowed)))) == PlaceTaking(use: .copy))
    }

    @Test func `is lent to a borrowing parameter`() {
        #expect(argument(.borrowed).taking(boss(.int)) == PlaceTaking(use: .lend))
    }

    @Test func `is reported where a parameter borrows it for change`() {
        let error = PlaceError(.unmarkedMutableLend(name: "keep", type: "mutable &Int", place: "boss"))
        #expect(argument(.mutable).taking(boss(.int)) == PlaceTaking(use: nil, error: error))
    }

    @Test func `is borrowed by a 'ref let', which reports its missing '&' and keeps its meaning`() {
        let error = PlaceError(.unreferencedPlace(place: "boss"), keepsMeaning: true)
        #expect(Position.referenceDeclaration.taking(boss(.int)) == PlaceTaking(use: .borrow, error: error))
    }

    @Test func `is borrowed by a 'ref var'`() {
        #expect(Position.mutableReferenceDeclaration.taking(boss(.int)) == PlaceTaking(use: .borrow))
    }
}

@Suite struct `A place of a struct or an array type` {
    @Test(arguments: [enemy, pair])
    func `is lent to a borrowing parameter`(_ type: RayoType) {
        #expect(argument(.borrowed).taking(boss(type)) == PlaceTaking(use: .lend))
    }

    @Test(arguments: [enemy, pair])
    func `is reported where a parameter borrows it for change`(_ type: RayoType) {
        let error = PlaceError(.unmarkedMutableLend(name: "keep", type: "mutable &\(type)", place: "boss"))
        #expect(argument(.mutable).taking(boss(type)) == PlaceTaking(use: nil, error: error))
    }

    @Test(arguments: [enemy, pair])
    func `given to an owning parameter names 'consume' and 'copy' where code may move out of it`(_ type: RayoType) {
        let marks = PlaceMarks("boss", mayMove: true, mayLend: false)
        let error = PlaceError(.unmarkedOwnedArgument(name: "keep", type: .named("\(type)"), marks: marks))
        #expect(argument(.owned).taking(boss(type, in: .local(.var))) == PlaceTaking(use: .move, error: error))
    }

    @Test func `given to an owning parameter names 'copy' alone where code can't move out of it`() {
        let marks = PlaceMarks("boss", mayMove: false, mayLend: false)
        let error = PlaceError(.unmarkedOwnedArgument(name: "keep", type: "Enemy", marks: marks))
        let taking = PlaceTaking(use: .move, error: error)
        #expect(argument(.owned).taking(boss(enemy, in: .local(.parameter(.borrowed)))) == taking)
        #expect(argument(.owned).taking(boss(enemy, liesInElement: true)) == taking)
        #expect(argument(.owned).taking(boss(enemy, in: .pointee)) == taking)
    }

    @Test func `given to an owning parameter names '&' where another function of its name borrows it`() {
        let marks = PlaceMarks("boss", mayMove: true, mayLend: true)
        let error = PlaceError(.unmarkedOwnedArgument(name: "keep", type: "Enemy", marks: marks))
        #expect(argument(.owned, lendable: true).taking(boss(enemy)) == PlaceTaking(use: .move, error: error))
    }

    @Test(arguments: [enemy, pair])
    func `is lent to '.init(repeating:)', which copies it into each element`(_ type: RayoType) {
        #expect(argument(.owned, of: .repeatedElement).taking(boss(type)) == PlaceTaking(use: .lend))
    }

    @Test(arguments: ["let", "var"])
    func `given to a 'let' or a 'var' is reported`(_ keyword: String) {
        let position = Position.ownerDeclaration(keyword: keyword)
        let movable = PlaceMarks("boss", mayMove: true, mayLend: false)
        let taking = PlaceTaking(use: .move, error: PlaceError(.ownerBorrowsPlace(keyword: keyword, marks: movable)))
        #expect(position.taking(boss(enemy)) == taking)
        #expect(position.taking(boss(pair)) == taking)
    }

    @Test(arguments: ["let", "var"])
    func `given to a 'let' or a 'var' names 'copy' alone where code can't move out of it`(_ keyword: String) {
        let marks = PlaceMarks("boss", mayMove: false, mayLend: false)
        let taking = PlaceTaking(use: .move, error: PlaceError(.ownerBorrowsPlace(keyword: keyword, marks: marks)))
        #expect(Position.ownerDeclaration(keyword: keyword).taking(boss(enemy, in: .local(.refLet))) == taking)
        #expect(Position.ownerDeclaration(keyword: keyword).taking(boss(enemy, liesInElement: true)) == taking)
    }

    @Test(arguments: [enemy, pair])
    func `is borrowed by a 'ref let', which reports its missing '&' and keeps its meaning`(_ type: RayoType) {
        let error = PlaceError(.unreferencedPlace(place: "boss"), keepsMeaning: true)
        #expect(Position.referenceDeclaration.taking(boss(type)) == PlaceTaking(use: .borrow, error: error))
    }

    @Test(arguments: [enemy, pair])
    func `is borrowed by a 'ref var'`(_ type: RayoType) {
        #expect(Position.mutableReferenceDeclaration.taking(boss(type)) == PlaceTaking(use: .borrow))
    }

    @Test(arguments: [Position.assignment, .drop])
    func `given to '=' or '_ =' names the marks that fit`(_ position: Position) {
        let movable = PlaceError(.assignmentBorrowsPlace(marks: PlaceMarks("boss", mayMove: true, mayLend: false)))
        let unmovable = PlaceError(.assignmentBorrowsPlace(marks: PlaceMarks("boss", mayMove: false, mayLend: false)))
        #expect(position.taking(boss(enemy)) == PlaceTaking(use: .move, error: movable))
        #expect(position.taking(boss(pair, in: .local(.refLet))) == PlaceTaking(use: .move, error: unmovable))
    }

    @Test(arguments: [enemy, pair])
    func `given to 'return' names 'consume' and 'copy' where code may move out of it`(_ type: RayoType) {
        let marks = PlaceMarks("boss", mayMove: true, mayLend: false)
        let error = PlaceError(.unmarkedReturnedPlace(type: .named("\(type)"), marks: marks))
        let taking = Position.returned.taking(boss(type, in: .local(.parameter(.owned))))
        #expect(taking == PlaceTaking(use: .move, error: error))
    }

    @Test func `given to 'return' names 'copy' alone where code can't move out of it`() {
        let marks = PlaceMarks("boss", mayMove: false, mayLend: false)
        let error = PlaceError(.unmarkedReturnedPlace(type: "Enemy", marks: marks))
        let taking = PlaceTaking(use: .move, error: error)
        #expect(Position.returned.taking(boss(enemy, in: .local(.parameter(.borrowed)))) == taking)
    }

    @Test(arguments: [enemy, pair])
    func `given to an array literal's element names 'consume' and 'copy' where code may move out of it`(
        _ type: RayoType,
    ) {
        let marks = PlaceMarks("boss", mayMove: true, mayLend: false)
        let error = PlaceError(.unmarkedArrayElement(type: .named("\(type)"), marks: marks))
        #expect(Position.arrayElement.taking(boss(type, in: .local(.var))) == PlaceTaking(use: .move, error: error))
    }

    @Test func `given to an array literal's element names 'copy' alone where code can't move out of it`() {
        let marks = PlaceMarks("boss", mayMove: false, mayLend: false)
        let error = PlaceError(.unmarkedArrayElement(type: "Enemy", marks: marks))
        #expect(Position.arrayElement.taking(boss(enemy, liesInElement: true)) == PlaceTaking(use: .move, error: error))
    }

    @Test(arguments: [enemy, pair])
    func `is lent where a position only reads its value`(_ type: RayoType) {
        #expect(Position.statement.taking(boss(type)) == PlaceTaking(use: .lend))
        #expect(Position.operand.taking(boss(type)) == PlaceTaking(use: .lend))
    }

    @Test(arguments: [enemy, pair])
    func `given to a declaration of '_' is lent, since nothing takes it`(_ type: RayoType) {
        #expect(Position.unnamedDeclaration.taking(boss(type)) == PlaceTaking(use: .lend))
    }

    @Test(arguments: [enemy, pair])
    func `is moved into the 'consuming' method called on it, with no mark`(_ type: RayoType) {
        #expect(Position.consumedReceiver.taking(boss(type)) == PlaceTaking(use: .move))
    }

    @Test(arguments: everyPosition)
    func `is moved without a mark into a 'consuming' method alone`(_ position: Position) {
        let taking = position.taking(boss(enemy))
        #expect(taking.use != .move || taking.error != nil || PositionCase(position) == .consumedReceiver)
    }
}

@Suite struct `A place in a temporary` {
    @Test(arguments: everyPosition)
    func `reports no mark, since it is a value that dies with its statement`(_ position: Position) {
        #expect(position.taking(boss(enemy, in: .temporary)).error == nil)
        #expect(position.taking(boss(.int, in: .temporary)).error == nil)
    }

    @Test func `is taken as the position takes a value`() {
        #expect(argument(.owned).taking(boss(enemy, in: .temporary)) == PlaceTaking(use: .move))
        let declaration = Position.ownerDeclaration(keyword: "let")
        #expect(declaration.taking(boss(enemy, in: .temporary)) == PlaceTaking(use: .move))
        #expect(Position.assignment.taking(boss(enemy, in: .temporary)) == PlaceTaking(use: .move))
        #expect(argument(.borrowed).taking(boss(enemy, in: .temporary)) == PlaceTaking(use: .lend))
        #expect(Position.drop.taking(boss(.int, in: .temporary)) == PlaceTaking(use: .copy))
    }

    @Test func `is refused where a parameter borrows it for change`() {
        #expect(argument(.mutable).taking(boss(enemy, in: .temporary)) == PlaceTaking(use: nil))
    }
}

@Suite struct `A value that no local holds` {
    @Test(arguments: ParameterKind.allCases)
    func `is refused by a parameter that borrows it for change, which would change only its temporary`(
        _ kind: ParameterKind,
    ) {
        #expect(takingValue(by: argument(.mutable, of: kind)) == .refused(.assignToTemporary(temporary: "makeBoss()")))
    }

    @Test func `is reported where a parameter that borrows it isn't lent temporaries`() {
        #expect(takingValue(by: argument(.borrowed)) == .takes(reporting: .unsupportedLentValue))
    }

    @Test func `is lent to a parameter that is lent temporaries, as a built-in's is`() {
        let builtin = ArgumentParameter(
            callee: "print",
            convention: .borrowed,
            kind: .function,
            lentTemporary: .lent,
            isBorrowedByOverload: false,
        )
        #expect(takingValue(by: .argument(builtin)) == .takes(reporting: nil))
    }

    @Test(arguments: [ParameterConvention.borrowed, .mutable])
    func `is refused by either form of 'ptr(to:)', since its address would outlive it`(
        _ convention: ParameterConvention,
    ) {
        let address = ArgumentParameter(
            callee: "ptr",
            convention: convention,
            kind: .function,
            lentTemporary: .refused,
            isBorrowedByOverload: false,
        )
        #expect(takingValue(by: .argument(address)) == .refused(.addressOfTemporary(temporary: "makeBoss()")))
    }

    @Test func `is reported by a 'ref let', which has no place to refer to`() {
        #expect(takingValue(by: .referenceDeclaration) == .takes(reporting: .referenceToValue))
    }

    @Test(arguments: everyPosition.filter {
        switch $0 {
        case .argument(let parameter):
            parameter.convention == .owned
        case .referenceDeclaration:
            false
        default:
            true
        }
    })
    func `is taken as it stands by any other position`(_ position: Position) {
        #expect(takingValue(by: position) == .takes(reporting: nil))
    }
}

@Suite struct `The mark that drops a place` {
    @Test func `is '_ =' alone for a place of an implicitly copyable type`() {
        #expect(dropMark(of: boss(.int)) == .bare)
        #expect(dropMark(of: boss(.uint, in: .local(.parameter(.borrowed)))) == .bare)
    }

    @Test(arguments: [enemy, pair])
    func `is 'consume' where code may move out of the place`(_ type: RayoType) {
        #expect(dropMark(of: boss(type)) == .consume)
        #expect(dropMark(of: boss(type, in: .local(.parameter(.owned)))) == .consume)
    }

    @Test(arguments: [enemy, pair])
    func `is '_ = copy' where code can't move out of the place`(_ type: RayoType) {
        #expect(dropMark(of: boss(type, in: .local(.parameter(.borrowed)))) == .copy)
        #expect(dropMark(of: boss(type, liesInElement: true)) == .copy)
    }

    @Test(arguments: [enemy, pair])
    func `is missing for an element of a temporary, which only drops whole`(_ type: RayoType) {
        #expect(dropMark(of: boss(type, in: .temporary, liesInElement: true)) == nil)
    }

    @Test func `is '_ =' alone for a place in a temporary, other than an array's element`() {
        #expect(dropMark(of: boss(enemy, in: .temporary)) == .bare)
    }

    @Test(arguments: [RayoType.int, enemy, pair])
    func `is '_ =' alone just where '_ =' takes the place bare, by a copy or by a move that the place allows`(
        _ type: RayoType,
    ) {
        let holders: [MoveSource.Holder] = [.local(.let), .local(.parameter(.borrowed)), .temporary, .pointee]
        for holder in holders {
            for liesInElement in [false, true] {
                let place = boss(type, in: holder, liesInElement: liesInElement)
                let isTakenBare = Position.drop.taking(place).error == nil
                let givesItsValue = place.copyability == .implicit || place.source.allowsMove
                #expect((dropMark(of: place) == .bare) == (isTakenBare && givesItsValue))
            }
        }
    }

    /// The mark that drops the value of `place`.
    private func dropMark(of place: borrowing GivenPlace) -> DropMark? {
        place.source.dropMark(ofValueCopied: place.copyability)
    }
}

@Suite struct `A place of a move-only type` {
    @Test(arguments: [
        argument(.owned), .ownerDeclaration(keyword: "let"), .assignment, .drop, .returned, .arrayElement,
        .matchSubject(.none), .loopSubject(.none),
    ] as [Position])
    func `given to a position that owns its value names 'consume' and never 'copy'`(_ position: Position) throws {
        let taking = position.taking(boss(ticket, holdsEnum: true))
        let message = try #require(taking.error).code.message
        #expect(taking.use == .move)
        #expect(message.contains("'consume boss'"))
        #expect(!message.contains("copy"))
    }

    @Test func `names the borrows that fit beside 'consume'`() {
        let marks = PlaceMarks("boss", mayMove: true, mayCopy: false, mayLend: true, mayLendForChange: true)
        let taking = Position.matchSubject(.mutable).taking(boss(ticket, holdsEnum: true))
        #expect(taking == PlaceTaking(use: .move, error: PlaceError(.bareEnumSubject(marks: marks))))
    }

    @Test(arguments: [
        argument(.owned), .assignment, .drop, .returned, .arrayElement, .matchSubject(.none), .loopSubject(.none),
    ] as [Position])
    func `is moved with no error of the position's own where no mark fits it`(_ position: Position) {
        for place in unmovable {
            #expect(position.taking(place) == PlaceTaking(use: .move))
        }
    }

    @Test func `given to a 'let' names a 'ref let' alone where no mark fits it`() {
        let taking = Position.ownerDeclaration(keyword: "let").taking(unmovable[0])
        #expect(taking.error?.code.message == "a 'let' can't borrow 'boss'; write '&boss' and declare 'ref let'")
    }

    @Test func `is lent where a position only reads its value`() {
        #expect(Position.operand.taking(boss(ticket)) == PlaceTaking(use: .lend))
        #expect(argument(.borrowed).taking(boss(ticket)) == PlaceTaking(use: .lend))
    }

    @Test func `is dropped by 'consume', and by nothing where code can't move out of it`() {
        #expect(boss(ticket).source.dropMark(ofValueCopied: .moveOnly) == .consume)
        #expect(unmovable.allSatisfy { $0.source.dropMark(ofValueCopied: .moveOnly) == nil })
    }

    /// The place in each holder that code can't move out of.
    private let unmovable = [
        boss(ticket, in: .local(.parameter(.borrowed)), holdsEnum: true),
        boss(ticket, liesInElement: true, holdsEnum: true),
        boss(ticket, in: .temporary, liesInElement: true, holdsEnum: true),
        boss(ticket, in: .pointee, holdsEnum: true),
    ]
}
