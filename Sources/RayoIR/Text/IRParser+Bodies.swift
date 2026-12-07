import RayoCheckedProgram

extension IRParser {
    /// Reads a function's body between braces: its locals, then its blocks.
    mutating func body() throws(IRTextError) -> IRBody {
        try expect("{")
        localCount = 0
        blockReferences = []
        begunAccesses = []
        accessReferences = []

        // The locals come first, each numbered by its ID.
        var locals: [IRLocal] = []
        while let local = try local() {
            locals.append(local)
            localCount += 1
        }

        // Each block follows under its label, numbered by its ID.
        var blocks: [BasicBlock] = []
        while !consume("}") {
            blocks.append(try block(numbered: blocks.count))
        }

        // A block that a terminator names must be among them.
        for reference in blockReferences where reference.block.index >= blocks.count {
            throw IRTextError(at: reference.token, "no block is labelled bb\(reference.block.index)")
        }
        // So must the access that a statement or an argument names.
        for reference in accessReferences where !begunAccesses.contains(reference.access) {
            throw IRTextError(at: reference.token, "no statement begins a\(reference.access.index)")
        }
        return IRBody(locals: locals, blocks: blocks)
    }

    /// Reads `kind %N name: Type @range`, or `temp %N: Type`, where `N` is the local's ID; or nil where the current
    /// token starts no local.
    private mutating func local() throws(IRTextError) -> IRLocal? {
        guard case .word(let keyword) = current.kind else { return nil }
        // A parameter's convention follows its name, so its keyword stands for a parameter of any convention.
        let kind = [LocalKind.let, .refLet, .var, .parameter(.borrowed)].first { $0.keyword == keyword }
        guard kind != nil || keyword == "temp" else { return nil }
        advance()

        // The local's number is its ID, so the locals come in order.
        try expect("%")
        let number = current
        guard try integer() == localCount else { throw IRTextError(at: number, "expected the local %\(localCount)") }

        // A temporary has a type alone, and a local the source declares a name before it and where it declares the
        // name after it.
        guard let kind else {
            try expect(":")
            return .temporary(try type())
        }
        let name = try word()
        try expect(":")
        let (declaredKind, type) = try kindAndType(of: kind)
        return .source(name: name, kind: declaredKind, type: type, range: try range())
    }

    /// Reads the type of a local of `kind`, after its convention where it is a parameter, and returns the local's
    /// kind, with that convention, and the type.
    private mutating func kindAndType(of kind: LocalKind) throws(IRTextError) -> (LocalKind, RayoType) {
        guard case .parameter = kind else { return (kind, try type()) }
        let (convention, type) = try conventionAndType()
        return (.parameter(convention), type)
    }

    /// Reads `bbN:`, then the block's statements, then its terminator.
    private mutating func block(numbered index: Int) throws(IRTextError) -> BasicBlock {
        let label = current
        guard try word() == "bb\(index)" else { throw IRTextError(at: label, "expected the label bb\(index)") }
        try expect(":")

        var statements: [Statement] = []
        while let statement = try statement() {
            statements.append(statement)
        }
        return BasicBlock(statements: statements, terminator: try terminator())
    }

    /// Reads `declare %N`, `retire %N`, `destination = value @range`, `begin aN access`, `end aN`, `depend place on
    /// aN` or `other_target_read %N`; or nil where the current token starts no statement.
    private mutating func statement() throws(IRTextError) -> Statement? {
        switch current.kind {
        case .word("declare"): try declaration()
        case .word("retire"): try retirement()
        case .word("begin"): try accessBeginning()
        case .word("end"): try accessEnd()
        case .word("depend"): try dependence()
        case .word("other_target_read"): try otherTargetRead()
        // A computation stores its value in a place, or drops it where the text writes `_`.
        case .word("_"), .symbol("%"), .symbol("*"): try computation()
        default: nil
        }
    }

    /// Reads `declare %N`.
    private mutating func declaration() throws(IRTextError) -> Statement {
        try expect(word: "declare")
        return .declare(try localReference())
    }

    /// Reads `retire %N`.
    private mutating func retirement() throws(IRTextError) -> Statement {
        try expect(word: "retire")
        return .retire(try localReference())
    }

    /// Reads `other_target_read %N`.
    private mutating func otherTargetRead() throws(IRTextError) -> Statement {
        try expect(word: "other_target_read")
        return .otherTargetRead(try localReference())
    }

    /// Reads `begin aN kind place @range`, where `N` is the access's ID, which no other statement of the function
    /// begins.
    private mutating func accessBeginning() throws(IRTextError) -> Statement {
        try expect(word: "begin")
        let token = current
        let id = try accessID()
        guard begunAccesses.insert(id).inserted else { throw IRTextError(at: token, "a\(id.index) is begun twice") }
        return .begin(id, try access())
    }

    /// Reads `kind place @range`, what an access does and the place it reaches, then `addressed` where its
    /// callee may keep the place's address.
    private mutating func access() throws(IRTextError) -> Access {
        let kindToken = current
        guard let kind = AccessKind(rawValue: try word()) else {
            throw IRTextError(at: kindToken, "expected 'read' or 'modify'")
        }
        let place = try place()
        let range = try range()
        return Access(kind, to: place, at: range, isAddressed: consume(word: "addressed"))
    }

    /// Reads `end aN`.
    private mutating func accessEnd() throws(IRTextError) -> Statement {
        try expect(word: "end")
        return .end(try accessReference())
    }

    /// Reads `depend place on aN`.
    private mutating func dependence() throws(IRTextError) -> Statement {
        try expect(word: "depend")
        let place = try place()
        try expect(word: "on")
        return .depend(place, on: try accessReference())
    }

    /// Reads `aN`, an access that a statement of the function must begin.
    mutating func accessReference() throws(IRTextError) -> AccessID {
        let token = current
        let id = try accessID()
        accessReferences.append((id, token))
        return id
    }

    /// Reads `aN`, the access whose ID is `N`.
    private mutating func accessID() throws(IRTextError) -> AccessID {
        let token = current
        let name = try word()
        guard Self.isAccessName(name), let index = Int(name.dropFirst()) else {
            throw IRTextError(at: token, "expected an access, found '\(name)'")
        }
        return AccessID(index: index)
    }

    /// Reads `destination = value @range`.
    private mutating func computation() throws(IRTextError) -> Statement {
        let destination = try destination()
        try expect("=")
        let value = try rvalue()
        return .compute(destination: destination, value: value, range: try range())
    }

    /// Reads `_`, which drops a computation's value, or a place and where the source names it.
    private mutating func destination() throws(IRTextError) -> Destination? {
        guard current.kind != .word("_") else {
            advance()
            return nil
        }
        let place = try place()
        return Destination(place, at: try range())
    }

    /// Reads `goto bbN`, `branch condition, bbN, bbM`, `return`, `return result` or `unreachable`.
    private mutating func terminator() throws(IRTextError) -> Terminator {
        // A terminator starts with the word that names it, which the rest of it follows.
        if consume(word: "goto") { return .goto(try blockReference()) }
        if consume(word: "branch") { return try branch() }
        if consume(word: "return") { return .return(startsOperand ? try operand() : nil) }
        if consume(word: "unreachable") { return .unreachable }
        throw expected("a statement or a terminator")
    }

    /// Reads `condition, bbN, bbM`, the rest of a branch.
    private mutating func branch() throws(IRTextError) -> Terminator {
        let condition = try operand()
        try expect(",")
        let then = try blockReference()
        try expect(",")
        return .branch(condition, then: then, otherwise: try blockReference())
    }

    /// Reads `bbN`, a block that the function's blocks must hold.
    private mutating func blockReference() throws(IRTextError) -> BlockID {
        let token = current
        let label = try word()
        guard label.hasPrefix("bb"), let index = Int(label.dropFirst(2)) else {
            throw IRTextError(at: token, "expected a block's label, found '\(label)'")
        }
        blockReferences.append((BlockID(index: index), token))
        return BlockID(index: index)
    }

    /// Reads `%N`, a local the function declares.
    mutating func localReference() throws(IRTextError) -> LocalID {
        try expect("%")
        let token = current
        let index = try integer()
        guard index < localCount else { throw IRTextError(at: token, "no local is numbered %\(index)") }
        return LocalID(index: index)
    }
}
