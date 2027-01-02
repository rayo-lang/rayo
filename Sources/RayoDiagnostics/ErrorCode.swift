/// An error or a warning the compiler reports in a program. A code's number never changes and is never reused,
/// whatever its severity, so a diagnostic can be looked up by its number.
@Diagnostics
public enum ErrorCode: Sendable, Hashable {
    // MARK: Lexing

    @Code(1, error: "the file isn't valid UTF-8")
    case notUTF8

    @Code(2, error: "the block comment has no closing '*/'")
    case unterminatedBlockComment

    @Code(3, error: "'{digit}' isn't a digit in {base}")
    case invalidDigit(digit: String, base: String)

    @Code(4, error: "expected digits after '{prefix}'")
    case missingDigits(prefix: String)

    // 5 is a parsing error's.

    @Code(6, error: "a '_' goes only between two digits")
    case misplacedDigitSeparator

    @Code(7, error: "backticks go only around a keyword")
    case quotedNonkeyword

    @Code(8, error: "the '`' has no closing '`' on its line")
    case unclosedBacktick

    // MARK: Parsing

    /// The literal is an array's count. Any other one takes a type, and the error names that.
    @Code(5, error: "the integer literal doesn't fit in 64 bits")
    case literalExceeds64Bits

    @Code(101, error: "unexpected character {character}")
    case unexpectedCharacter(character: SourceCharacter)

    // 102 is unused, and stays so.

    @Code(103, error: "the '}' has no matching '{'")
    case unmatchedBrace

    @Code(104, error: "expected {keywords} to begin a declaration, found {found}")
    case missingDeclaration(keywords: DeclarationKeywords, found: FoundToken)

    @Code(105, error: "expected a newline or ';' after the declaration, found {found}")
    case unendedDeclaration(found: FoundToken)

    @Code(106, error: "expected the function's name, found {found}")
    case missingFunctionName(found: FoundToken)

    @Code(107, error: "expected '(' after the function's name, found {found}")
    case missingParameterList(found: FoundToken)

    @Code(108, error: "expected ')' after '(', found {found}")
    case unclosedEmptyParentheses(found: FoundToken)

    @Code(109, error: "expected a type, found {found}")
    case missingType(found: FoundToken)

    @Code(110, error: "expected '{' to begin a block, found {found}")
    case missingBlock(found: FoundToken)

    @Code(111, error: "expected '}' to close the block, found {found}")
    case unclosedBlock(found: FoundToken)

    @Code(112, error: "expected a newline or ';' after the statement, found {found}")
    case unendedStatement(found: FoundToken)

    @Code(113, error: "expected the local's name, found {found}")
    case missingBindingName(found: FoundToken)

    // 114 is unused, and stays so.

    @Code(115, error: "expected an expression, found {found}")
    case missingExpression(found: FoundToken)

    @Code(116, error: "expected a name after 'copy', found {found}")
    case missingCopiedName(found: FoundToken)

    @Code(117, error: "expected ')' to close the arguments, found {found}")
    case unclosedArguments(found: FoundToken)

    @Code(118, error: "expected ')' to close the parenthesized expression, found {found}")
    case unclosedParenthesizedExpression(found: FoundToken)

    @Code(119, error: "expected ')' to close the parameters, found {found}")
    case unclosedParameters(found: FoundToken)

    @Code(120, error: "expected the parameter's name, found {found}")
    case missingParameterName(found: FoundToken)

    @Code(121, error: "expected ':' and the parameter's type, found {found}")
    case missingParameterType(found: FoundToken)

    @Code(122, error: "expected the struct's name, found {found}")
    case missingStructName(found: FoundToken)

    @Code(123, error: "expected 'var' or 'let' to begin a field, found {found}")
    case missingFieldKind(found: FoundToken)

    @Code(124, error: "expected the field's name, found {found}")
    case missingFieldName(found: FoundToken)

    @Code(125, error: "expected ')' to close the fields, found {found}")
    case unclosedFields(found: FoundToken)

    @Code(126, error: "expected '}' to close the struct's body, found {found}")
    case unclosedStructBody(found: FoundToken)

    @Code(127, error: "expected a member's name after '.', found {found}")
    case missingMemberName(found: FoundToken)

    @Code(128, error: "expected the array's count, found {found}")
    case missingArrayCount(found: FoundToken)

    @Code(129, error: "expected 'of' after the array's count, found {found}")
    case missingArrayOf(found: FoundToken)

    @Code(130, error: "expected ']' to close the array type, found {found}")
    case unclosedArrayType(found: FoundToken)

    @Code(131, error: "expected ']' to close the array literal, found {found}")
    case unclosedArrayLiteral(found: FoundToken)

    @Code(132, error: "expected ']' to close the index, found {found}")
    case unclosedIndex(found: FoundToken)

    @Code(133, error: "expected a name after 'consume', found {found}")
    case missingConsumedName(found: FoundToken)

    @Code(134, error: "expected 'let' or 'var' after 'ref', found {found}")
    case missingReferenceKind(found: FoundToken)

    @Code(135, error: "expected '=' and the place a 'ref' binding refers to, found {found}")
    case missingReferencedPlace(found: FoundToken)

    @Code(136, error: "expected a name after '&', found {found}")
    case missingLentName(found: FoundToken)

    // 137 is unused, and stays so.

    @Code(138, error: "the code nests more than {limit} levels deep")
    case nestingTooDeep(limit: Int)

    @Code(139, error: "expected the function's language in parentheses after 'extern', such as '(c)', found {found}")
    case missingExternLanguage(found: FoundToken)

    @Code(140, error: "expected 'func' after the function's language, found {found}")
    case missingExternFunc(found: FoundToken)

    @Code(141, error: "an 'extern' function can't have a body, since code in its language defines it")
    case externFunctionBody

    @Code(142, error: "expected 'if' after 'static', found {found}")
    case missingStaticIf(found: FoundToken)

    @Code(143, error: "expected 'func' after '{modifier}', found {found}")
    case missingFuncAfterModifier(modifier: String, found: FoundToken)

    @Code(144, error: "'{modifier}' is written more than once")
    case repeatedModifier(modifier: String)

    // 145 is unused, and stays so.

    @Code(146, error: "expected the enum's name, found {found}")
    case missingEnumName(found: FoundToken)

    @Code(147, error: "expected a case name, found {found}")
    case missingCaseName(found: FoundToken)

    @Code(148, error: "expected ')' to close the payload, found {found}")
    case unclosedPayload(found: FoundToken)

    @Code(149, error: "omit the parentheses for a case pattern without payloads")
    case emptyCasePattern

    @Code(150, error: "expected the loop's name after 'for', found {found}")
    case missingLoopName(found: FoundToken)

    @Code(151, error: "expected 'in' after the loop's name, found {found}")
    case missingLoopIn(found: FoundToken)

    @Code(152, error: "a float literal needs a digit before its '.', as in '0.5'")
    case floatWithoutLeadingDigit

    @Code(153, error: "'{spelling}' has whitespace on one side only; write it on both sides or on neither")
    case unevenRangeSpacing(spelling: String)

    @Code(154, error: "a 'deinit' takes no parameters; remove the parentheses")
    case deinitParameters

    @Code(155, error: "a 'deinit' returns nothing; remove the '->' and its type")
    case deinitResult

    @Code(156, error: "a 'deinit' takes no modifier; remove '{modifier}'")
    case deinitModifier(modifier: String)

    @Code(157, error: "expected a statement or '}', found {found}")
    case missingStatement(found: FoundToken)

    @Code(158, error: "expected '(' after 'init', found {found}")
    case missingInitParameterList(found: FoundToken)

    @Code(159, error: "an 'init' takes no modifier; remove '{modifier}'")
    case initModifier(modifier: String)

    @Code(160, error: "an 'init' takes no result type; remove the '->' and its type")
    case initResult

    @Code(161, error: "a 'where' clause isn't supported yet")
    case unsupportedWhereClause

    @Code(162, error: "an extension can't add a case; declare it in the enum's body")
    case extensionCase

    @Code(163, error: "an 'init' that can fail isn't supported yet")
    case unsupportedFailingInit

    // MARK: Checking

    // Checking errors hold 201 to 299, 320 to 328, and the numbers from 401, where a new one takes the next. Ownership
    // errors hold the rest of 301 to 399.

    @Code(201, error: "the module has no 'main' function, so it can't be built into an executable or run")
    case noMain

    @Code(202, error: "'{signature}' is declared more than once")
    case functionDeclaredTwice(signature: String)

    // 203 is unused, and stays so.

    @Code(204, error: "'main' must return {type}")
    case mainReturnsNonVoid(type: TypeName)

    @Code(205, error: "'{name}' isn't a type")
    case notAType(name: String)

    @Code(206, error: "'{name}' isn't declared")
    case notDeclared(name: String)

    @Code(207, error: "'{name}' is already declared")
    case alreadyDeclared(name: String)

    @Code(208, error: "'{name}' isn't a function")
    case notAFunction(name: String)

    // 209 is unused, and stays so.

    @Code(210, error: "'{name}' takes {takes}, but the call passes {passes}")
    case argumentCount(name: String, takes: ArgumentCount, passes: Int)

    @Code(211, error: "'{name}' is a function, not a value")
    case functionAsValue(name: String)

    @Code(212, error: "'_' can only be assigned to")
    case underscoreValue

    @Code(213, error: "expected {expected}, found {found}")
    case typeMismatch(expected: TypeName, found: TypeName)

    @Code(214, error: "'{op}' needs operands of the same type, found {left} and {right}")
    case operandsDiffer(op: String, left: TypeName, right: TypeName)

    @Code(215, error: "'{op}' needs {needs} operands, found {left} and {right}")
    case operandTypes(op: String, needs: TypeName, left: TypeName, right: TypeName)

    @Code(216, error: "'{op}' can't compare {type} values")
    case incomparable(op: String, type: TypeName)

    @Code(217, error: "the literal doesn't fit in {type.withArticle}")
    case literalDoesntFit(type: TypeName)

    @Code(218, error: "'_' can't be declared")
    case underscoreDeclared

    @Code(219, error: "the local '{name}' can't have {type.typePhrase}")
    case voidLocal(name: String, type: TypeName)

    // 220 is unused, and stays so.

    // 221 is unused, and stays so.

    @Code(222, error: "'{name}' is a function, so it can't change")
    case assignToFunction(name: String)

    @Code(223, error: "only '_ = value' can assign to '_'")
    case assignToUnderscore

    @Code(224, error: "'{keyword}' is only allowed inside a loop")
    case outsideLoop(keyword: String)

    @Code(225, error: "'return' needs a value of {type.typePhrase}")
    case missingReturnValue(type: TypeName)

    @Code(226, error: "'{signature}' can reach its end without returning a value")
    case missingReturn(signature: String)

    @Code(227, error: "the result type of '{signature}' depends on itself; write it after '->'")
    case resultDependsOnItself(signature: String)

    @Code(331, error:
        "finding the result type of '{signature}' nests more than {limit} levels deep; write it after '->'")
    case resultTooDeep(signature: String, limit: Int)

    @Code(228, error: "expected {expected} before the argument, found {found}")
    case argumentLabel(expected: ArgumentLabel, found: ArgumentLabel)

    @Code(229, error: "'main' takes no parameters")
    case mainTakesParameters

    @Code(230, error: "'{name}' is a '&{type}' parameter, so it can't change; take it as 'mutable &{type}'")
    case changeOfBorrowedParameter(name: String, type: TypeName)

    @Code(231, error: "no '{name}' takes the arguments ({arguments})")
    case noMatchingFunction(name: String, arguments: String)

    // 232 is unused, and stays so.

    @Code(233, error: "default arguments aren't supported")
    case defaultArgument

    @Code(234, error: "the parameter '{name}' can't have {type.typePhrase}")
    case voidParameter(name: String, type: TypeName)

    @Code(235, error: "{type.definite} value isn't used; write {drop} before it to drop it")
    case unusedValue(type: TypeName, drop: DropMark)

    @Code(236, error: "'{name}' needs a type or a value")
    case missingLocalType(name: String)

    @Code(237, error: "'{name}' needs a type")
    case missingFieldType(name: String)

    @Code(238, error: "the field '{name}' can't have {type.typePhrase}")
    case voidField(name: String, type: TypeName)

    @Code(239, error: "'{name}' contains itself")
    case containsItself(name: String)

    @Code(240, error: "field defaults aren't supported")
    case fieldDefault

    // 241 is unused, and stays so.

    @Code(242, error: "'{name}' is a type, not a value")
    case typeAsValue(name: String)

    @Code(243, error: "'{name}' is a type, so it can't change")
    case assignToType(name: String)

    @Code(244, error: "{type} has no field '{field}'")
    case noSuchField(type: TypeName, field: String)

    @Code(245, error: "the call leaves out the field '{field}'")
    case fieldLeftOut(field: String)

    @Code(246, error: "the call gives the field '{field}' more than once")
    case fieldGivenTwice(field: String)

    @Code(247, error: "'{field}' must come before '{after}'")
    case fieldOutOfOrder(field: String, after: String)

    @Code(248, error: "the field '{field}' takes {expected}, found {found}")
    case fieldTypeMismatch(field: String, expected: TypeName, found: TypeName)

    @Code(249, error: "the argument names no field of {type}")
    case argumentNamesNoField(type: TypeName)

    // 250 is unused, and stays so.

    @Code(251, error: "'{name}' is a 'let', so its fields and elements can't change")
    case changeOfPartOfLet(name: String)

    @Code(252, error: "'{field}' is a 'let' field, so it can't change")
    case changeOfLetField(field: String)

    @Code(253, error: "an 'if' used for its value needs an 'else'")
    case valueIfWithoutElse

    @Code(254, error: "the 'if' gives {first} in one branch and {second} in another")
    case branchTypesDiffer(first: TypeName, second: TypeName)

    @Code(255, error: "no branch of the 'if' runs to its end, so the 'if' has no value")
    case valueIfLeavesEveryBranch

    @Code(256, error: "{type} has no methods")
    case noMethods(type: TypeName)

    @Code(257, error: "implicit members of {type} aren't supported")
    case unsupportedImplicitMember(type: TypeName)

    @Code(258, error: "'{op}' needs integer operands, found {left} and {right}")
    case integerOperands(op: String, left: TypeName, right: TypeName)

    @Code(259, error: "'{op}' needs a signed operand, found {found}")
    case signedOperand(op: String, found: TypeName)

    @Code(260, error: "the call fits more than one '{name}'")
    case ambiguousCall(name: String)

    @Code(261, error: "a {type} literal needs {needs}, found {found}")
    case arrayLiteralCount(type: TypeName, needs: ElementCount, found: Int)

    @Code(262, error: "an empty array literal needs a type")
    case emptyArrayLiteral

    @Code(263, error: "the array literal holds {settled} in one element and {other} in another")
    case elementTypesDiffer(settled: TypeName, other: TypeName)

    @Code(264, error: "an array's elements can't have {type.typePhrase}")
    case voidElement(type: TypeName)

    @Code(265, error: "the array's size in bytes doesn't fit in an Int")
    case arrayTooLarge

    @Code(266, error: "the size of '{name}' in bytes doesn't fit in an Int")
    case structTooLarge(name: String)

    @Code(332, error: "'{name}' and what it holds nest more than {limit} structs and enums deep")
    case holdsTooDeep(name: String, limit: Int)

    @Code(333, error: "the type of the address nests pointers and arrays more than {limit} levels deep")
    case addressTooDeep(limit: Int)

    @Code(267, error: "the implicit member '.{name}' needs a type")
    case implicitMemberWithoutType(name: String)

    @Code(268, error: "'.init(each:)' isn't supported")
    case unsupportedEachInitializer

    @Code(269, error: "'.init' must be called")
    case uncalledInitializer

    @Code(270, error: "{type} has no member '{name}'")
    case noSuchMember(type: TypeName, name: String)

    @Code(271, error: "only an array or a pointer can be indexed, found {found}")
    case notIndexable(found: TypeName)

    @Code(272, error: "an index needs a UInt, found {found}")
    case indexNotUInt(found: TypeName)

    @Code(273, error: "an array's 'count' is fixed by its type, so it can't change")
    case changeOfCount

    @Code(274, error: "index {index} is out of range for a {type}")
    case indexOutOfRange(index: UInt64, type: TypeName)

    @Code(275, error: "this declaration isn't supported in the body of a type or an extension")
    case unsupportedMember

    @Code(276, error: "{type.withArticle} is too large to hold on the stack")
    case tooLargeForStack(type: TypeName)

    @Code(277, error:
        "a '{keyword}' can't borrow '{marks.place}'; write {marks.orReference} and declare 'ref let'")
    case ownerBorrowsPlace(keyword: String, marks: PlaceMarks)

    @Code(278, error: "an assignment can't borrow '{marks.place}'; write {marks}")
    case assignmentBorrowsPlace(marks: PlaceMarks)

    @Code(279, error:
        "'{marks.place}' ends with its block before '{binding}' does; declare 'let' and write {marks}")
    case referenceOutlivesPlace(binding: String, marks: PlaceMarks)

    @Code(329, error:
        "'{place}' ends with its block before its value is used; hold the value in a local declared outside the block")
    case lentPastBlock(place: String)

    @Code(280, error: "a 'ref let' refers to a place, not a value; declare 'let' or 'var' to own the value")
    case referenceToValue

    @Code(281, error: "'ref var' isn't supported")
    case unsupportedReferenceVar

    // 282 is unused, and stays so.

    // 283 is unused, and stays so.

    @Code(284, error: "'{name}' takes {type.withArticle}, not a reference; remove the '&'")
    case referenceToOwnedParameter(name: String, type: TypeName)

    @Code(285, error:
        "'&' is only supported as a call's argument, a 'ref let' value, or the whole subject of a 'when' or a 'for'")
    case unsupportedReference

    @Code(286, error: "lending a value that no local holds isn't supported; put it in a 'let' and lend that")
    case unsupportedLentValue

    @Code(287, error: "a 'ref let' takes a reference; write '&{place}'")
    case unreferencedPlace(place: String)

    @Code(288, error: "a '{keyword}' holding a reference isn't supported; declare 'ref let', or remove the '&'")
    case unsupportedHeldReference(keyword: String)

    @Code(289, error:
        "'mutable' is only supported on a call's whole argument, or the whole subject of a 'when' or a 'for'")
    case unsupportedMutableReference

    @Code(290, error: "'mutable' takes a place, not a reference; write 'mutable {place}'")
    case mutableOfReference(place: String)

    @Code(291, error: "changing '{temporary}' does nothing, since it's dropped right after; store it in a 'var' first")
    case assignToTemporary(temporary: String)

    @Code(292, error: "'{name}' takes {type.withArticle}; write {marks}")
    case unmarkedOwnedArgument(name: String, type: TypeName, marks: PlaceMarks)

    @Code(293, error: "'{name}' takes '{type}'; write 'mutable {place}'")
    case unmarkedMutableLend(name: String, type: String, place: String)

    @Code(294, error: "'{name}' takes '{type}', not a mutable reference; remove the 'mutable'")
    case mutableToNonMutableParameter(name: String, type: String)

    @Code(295, error: "'{name}' is a 'let', so it can't change; declare it 'var'")
    case mutableOfLet(name: String)

    @Code(296, error: "'{name}' is a 'ref let', so it can't change")
    case mutableOfReferenceLet(name: String)

    @Code(297, error: "the function returns {type.withArticle}; write {marks}")
    case unmarkedReturnedPlace(type: TypeName, marks: PlaceMarks)

    @Code(298, error: "an array literal's element takes {type.withArticle}; write {marks}")
    case unmarkedArrayElement(type: TypeName, marks: PlaceMarks)

    @Code(299, error:
        "{found.withArticle} doesn't widen to {expected.withArticle}; write '{expected}(…)' to convert it")
    case numberDoesntWiden(found: TypeName, expected: TypeName)

    @Code(320, error: "'when' needs an enum value")
    case requiresEnum

    @Code(321, error: "'when' leaves out {cases}")
    case missingCases(cases: String)

    @Code(322, error: "write {marks} as the subject of 'when'")
    case bareEnumSubject(marks: PlaceMarks)

    @Code(323, error: "the pattern doesn't match a case of {type}")
    case invalidPattern(type: TypeName)

    @Code(324, error: "patterns of one arm must bind the same names with the same types")
    case differentBindings

    @Code(325, error: "case '{name}' carries no payload, so remove the parentheses")
    case calledEmptyCase(name: String)

    @Code(326, error: "'{name}' is bound by a 'when' or a 'for', so it can't be assigned as a whole")
    case reassignedPart(name: String)

    @Code(327, error: "enums without cases aren't supported yet")
    case unsupportedEmptyEnum

    @Code(328, error: "every arm of 'when' exits, so there is no value to infer a type from")
    case matchLeavesEveryArm

    @Code(401, error: "an 'unsafe' block used for its value needs an expression at its end")
    case valuelessUnsafeBlock

    @Code(402, error: "a pointer can't point to a value of {type.typePhrase}")
    case voidPointee(type: TypeName)

    @Code(403, error: "'{operation}' needs 'unsafe'; write 'unsafe' before it, or put it in an 'unsafe' block")
    case needsUnsafe(operation: String)

    @Code(404, error:
        "can't take the address of '{temporary}', since it's dropped right after; store it in a 'var' first")
    case addressOfTemporary(temporary: String)

    @Code(405, error: "'{operation}' needs a pointee type whose size isn't zero, and {type.typePhrase} has size 0")
    case emptyPointee(operation: String, type: TypeName)

    @Code(406, error: "'{operation}' takes a type, written as its name and '.self', such as 'UInt8.self'")
    case typeValueExpected(operation: String)

    @Code(407, error: "'{language}' isn't a language Rayo calls; write 'extern(c)' for a C function")
    case unknownExternLanguage(language: String)

    @Code(408, error: "an 'extern(c)' function takes and returns integers, Bools and pointers, not {type}")
    case unsupportedCType(type: TypeName)

    /// A second C function of one name in one module. A C function of a name std's prelude declares is E0412's.
    @Code(409, error: "'{name}' is already declared as an 'extern(c)' function, and two would be one C symbol")
    case cSymbolDeclaredTwice(name: String)

    @Code(410, error:
        "'static if' can only compare 'target.platform' with a platform by '==' or '!=', joined by '!', '&&' and '||'")
    case unsupportedStaticCondition

    @Code(411, error: "'.{name}' isn't a platform; rayoc builds for '.macOS', '.linux' and '.windows'")
    case unknownPlatform(name: String)

    /// A program's C function of a name std's prelude declares as a C function with other types. With the same types,
    /// the two are one C function.
    @Code(412, error: "'{name}' is a C function std declares as '{declaration}'; declare it with those types")
    case cSymbolDeclaredByPrelude(name: String, declaration: String)

    // 413 is unused, and stays so.

    @Code(414, error: "'static' declares a member of a type, so it needs the body of a type or an extension")
    case staticOutsideType

    @Code(415, error:
        "'Self' names the type of the body it's written in, and this is in no body of a type or an extension")
    case selfOutsideType

    @Code(416, error: "'{name}' is an instance member of {type}, which a static function can't reach")
    case instanceMemberInStaticBody(name: String, type: TypeName)

    @Code(417, error: "'{name}' is a static member of {type}; call it on the type, as '{type}.{name}'")
    case staticMemberThroughValue(name: String, type: TypeName)

    @Code(418, error: "'{first}' and '{second}' differ only in how they take 'self', so no call could tell them apart")
    case methodsDifferOnlyInSelf(first: String, second: String)

    @Code(419, error: "{type} has a field and a method both called '{name}'")
    case fieldAndMethodShareName(name: String, type: TypeName)

    @Code(420, error: "'{modifier}' declares a method, so it needs the body of a type or an extension")
    case methodModifierOutsideType(modifier: String)

    @Code(421, error: "'{second}' can't be written with '{first}'")
    case conflictingModifiers(first: String, second: String)

    @Code(422, error: "'self' names a method's receiver, and this is in no method's body")
    case selfOutsideMethod

    @Code(423, error: "'self' can't change in a method that isn't 'mutating'; declare the method 'mutating'")
    case changeOfSelfInPlainMethod

    @Code(424, error: "'{name}' is a method of {type}; call it on a value of the type")
    case methodThroughType(name: String, type: TypeName)

    @Code(425, error:
        "calling a method on part of a value that no local holds isn't supported; put the value in a 'let' first")
    case temporaryPartReceiver

    @Code(426, error: "'self' names a method's receiver, and a static function has none")
    case selfInStaticFunction

    @Code(427, error: "'{name}' is a method of {type}, not a value")
    case methodAsValue(name: String, type: TypeName)

    @Code(428, error: "'{name}' is a method of {type}, so it can't change")
    case assignToMethod(name: String, type: TypeName)

    @Code(429, error: "the 'when' gives {first} in one arm and {second} in another")
    case armTypesDiffer(first: TypeName, second: TypeName)

    @Code(430, error: "a range is only supported as the subject of a 'for' loop")
    case unsupportedRange

    @Code(431, error: "a 'for' loop goes over an inline array or an integer range, not {type.withArticle}")
    case notIterable(type: TypeName)

    @Code(432, error: "write {marks} as the subject of 'for'")
    case bareArraySubject(marks: PlaceMarks)

    @Code(433, error:
        "'{name}' refers to a part of '&{place}', so it can't change; write 'mutable {place}' as the subject")
    case changeThroughSharedSubject(name: String, place: String)

    @Code(434, error: "a float literal can't be {type.withArticle}")
    case floatLiteralAsInteger(type: TypeName)

    @Code(435, error: "a pattern compares with an integer or a Bool literal, never with a float")
    case floatPattern

    @Code(436, error: "'{name}' refers to a part of '&{place}', so it can't change")
    case changeOfSharedPart(name: String, place: String)

    @Code(437, error: "'{op}' needs number operands, found {left} and {right}")
    case numberOperands(op: String, left: TypeName, right: TypeName)

    @Code(438, error: "can't copy {type.withArticle}, since {cause}")
    case copyOfMoveOnly(type: TypeName, cause: MoveOnlyCause)

    @Code(439, error: "{type} isn't copyable, since {cause}")
    case listedCopyableIsMoveOnly(type: TypeName, cause: MoveOnlyCause)

    @Code(440, error: "'{name}' is listed more than once")
    case protocolListedTwice(name: String)

    @Code(441, error: "a type can't list both 'Copyable' and '~Copyable'")
    case copyableAndMoveOnly

    @Code(442, error: "only 'Copyable' and '~Copyable' are supported after a type's ':'")
    case unsupportedConformance

    /// A move-only value in a place that can't give it up, which no `_ =` can drop.
    @Code(443, error: "the statement names '{place}' and does nothing with it; remove it")
    case uselessPlace(place: String)

    @Code(444, error:
        "'{name}' returns nothing, since its body only destroys '{place}'; write a result type after '->' to return it")
    case resultOfDroppingBody(name: String, place: String)

    /// An array's element in a temporary, which only drops as a whole.
    @Code(445, error: "the statement names '{place}' and does nothing with it; write '_ = {holder}' to drop it all")
    case partOfUnusedValue(place: String, holder: String)

    @Code(446, error: "the module's own 'Copyable' hides the protocol here; rename it to list the protocol")
    case hiddenCopyable

    @Code(447, error: "a 'deinit' belongs in a type's body, since it says what destroying a value of the type does")
    case deinitOutsideType

    @Code(448, error: "'{type}' declares more than one 'deinit'")
    case deinitDeclaredTwice(type: String)

    /// A `deinit` that the source names, as in `torch.deinit()`, where `consume` or `_ =` destroys the value.
    @Code(449, error: "a 'deinit' is never called by name; write {drop} to destroy the value")
    case calledDeinit(drop: DropStatement)

    /// A `deinit` that the source names on a value that its place can't give up.
    @Code(450, error: "a 'deinit' is never called by name; it runs when the value is destroyed")
    case namedDeinit

    @Code(451, error: "'self' can't change in a 'deinit', which is already destroying it")
    case changeOfSelfInDeinit

    @Code(452, error: "'{field}' can't change in a 'deinit'; move it into a 'var' first")
    case changeOfFieldInDeinit(field: String)

    /// A name of a `when` or a `for` that owns its subject, and keeps it whole for the `deinit` of a type in it.
    @Code(
        453,
        error: "'{name}' can't change, since it names a part of a value kept whole for the 'deinit' of '{type}'"
    )
    case changeOfKeptPart(name: String, type: String)

    /// A name of a `when` or a `for` whose subject lies in an element of a temporary's array, which only drops as a
    /// whole.
    @Code(
        454,
        error:
        "'{name}' can't change, since it's part of '{temporary}', which is dropped right after; store that in a 'var'"
    )
    case changeOfPartOfTemporary(name: String, temporary: String)

    /// A change of a place that something else holds, named inside `unsafe` or in a branch of an `if` or a `when`.
    @Code(455, error: "can't change a place through '{reader}', which only reads it; {remedy}")
    case changeOfReadPlace(reader: String, remedy: ReadPlaceRemedy)

    /// A static function called by an implicit member, as in `.make()`, whose type the position gives.
    @Code(456, error: "calling a static function as '.{name}' isn't supported yet; write '{type}.{name}'")
    case unsupportedImplicitStaticCall(name: String, type: TypeName)

    @Code(457, error: "'{name}' is a field of {type}; name it on a value of the type")
    case fieldThroughType(name: String, type: TypeName)

    @Code(458, error: "'{type}.init' isn't supported yet; call the initializer by the type's name, as '{type}(…)'")
    case initializerThroughType(type: TypeName)

    @Code(459, error: "a value of a case can't have the label '_'; leave the label out")
    case underscoreCaseLabel

    @Code(460, error: "an 'init' belongs in the body of a type or an extension, since it makes a value of the type")
    case initOutsideType

    @Code(461, error: "'{signature}' takes the same arguments as the primary initializer '{primary}'")
    case initTakesPrimaryArguments(signature: String, primary: String)

    @Code(462, error: "'self.init' is a statement of a struct's 'init', whose value it makes")
    case misplacedSelfInit

    @Code(463, error:
        "'{signature}' never reaches the primary initializer, since no 'self.init' that it runs leads there")
    case endlessDelegation(signature: String)

    // 464 is unused, and stays so.

    @Code(465, error: "a 'deinit' in an extension isn't supported yet; declare it in the type's body")
    case deinitInExtension

    @Code(466, error: "an extension of {type} isn't supported yet")
    case unsupportedExtendedType(type: TypeName)

    @Code(467, error: "an extension can't list a protocol yet")
    case conformanceInExtension

    // MARK: Ownership

    @Code(301, error: "can't move the borrowed parameter '{name}'{remedy.beforeIt}")
    case moveFromParameter(name: String, remedy: CopyRemedy)

    @Code(302, error: "'{name}' was moved")
    case usedAfterMove(name: String)

    @Code(303, error: "'{name}' may have been moved")
    case usedAfterMaybeMove(name: String)

    @Code(304, error: "'{name}' isn't initialized")
    case usedUninitialized(name: String)

    @Code(305, error: "'{name}' isn't initialized on every path")
    case usedMaybeUninitialized(name: String)

    @Code(306, error: "'{name}' is a 'let', so it can't be assigned again")
    case letAssignedTwice(name: String)

    @Code(307, error: "'{name}' is a 'let', and may have been assigned already")
    case letMaybeAssignedTwice(name: String)

    @Code(308, error: "the value assigned to '{name}' is never read")
    case unreadValue(name: String)

    @Code(309, error: "'{field}' was moved out of '{name}', so '{name}' can't be used as a whole")
    case usedPartlyMoved(name: String, field: String)

    @Code(310, error: "'{field}' may have been moved out of '{name}', so '{name}' can't be used as a whole")
    case usedMaybePartlyMoved(name: String, field: String)

    @Code(311, error: "can't move '{field}' out of the borrowed parameter '{parameter}'{remedy.beforeIt}")
    case moveFieldFromParameter(field: String, parameter: String, remedy: CopyRemedy)

    @Code(312, error: "'{name}' can't be used while '{borrowed}' is mutably borrowed")
    case usedWhileMutablyBorrowed(name: String, borrowed: String)

    @Code(313, error: "'{name}' can't change while '{borrowed}' is borrowed")
    case changedWhileBorrowed(name: String, borrowed: String)

    @Code(314, error: "'{name}' can't be moved while '{borrowed}' is borrowed")
    case movedWhileBorrowed(name: String, borrowed: String)

    @Code(315, error: "can't move {part}{remedy.beforeIt}")
    case moveFromElement(part: ElementPart, remedy: CopyRemedy)

    @Code(316, error: "can't move '{name}', which refers to a place{remedy.beforeIt}")
    case moveFromReference(name: String, remedy: CopyRemedy)

    @Code(317, error: "can't move '{field}' out of '{local}', which refers to a place{remedy.beforeIt}")
    case moveFieldFromReference(field: String, local: String, remedy: CopyRemedy)

    @Code(318, warning: "the parameter '{drop.place}' is never read; write {drop} to drop it")
    case unreadParameter(drop: DropStatement)

    @Code(319, error: "can't move a value out of the place a pointer points to{remedy.beforeIt}")
    case moveFromPointee(remedy: CopyRemedy)

    @Code(330, error: "can't move a value out of a place that a branch only lends{remedy.beforePlace}")
    case moveFromLentPlace(remedy: CopyRemedy)

    @Code(334, error: "can't move '{part}' out, since the 'deinit' of '{type}' needs the whole value{remedy.beforeIt}")
    case moveOutOfDestroyed(part: String, type: String, remedy: CopyRemedy)

    @Code(335, error: "can't move 'self' in its own 'deinit', which is already destroying it")
    case moveOfSelfInDeinit

    @Code(336, error: "'self' doesn't exist here, since {maker.absence}")
    case selfNotMade(maker: SelfMaker)

    @Code(337, error: "'self' may not exist here, since {maker.possibleAbsence}")
    case selfMaybeNotMade(maker: SelfMaker)

    @Code(338, error: "{maker.repetition}")
    case selfMadeTwice(maker: SelfMaker)

    @Code(339, error: "{maker.possibleRepetition}")
    case selfMaybeMadeTwice(maker: SelfMaker)

    // MARK: Object code

    @Code(901, error: "object code generation failed: {reason}")
    case emissionFailed(reason: String)
}

extension ErrorCode {
    /// The number as an error message shows it, such as `E0113`.
    public var identifier: String {
        let digits = String(number)
        return "E" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }
}
