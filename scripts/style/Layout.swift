import Foundation
import SwiftParser
import SwiftSyntax

/// Checks source layout using token positions so comments and string contents stay opaque.
final class Layout: SyntaxVisitor {
    private let file: String
    private let positions: SourceLocationConverter
    private let audit: Bool

    init(file: consuming String, tree: borrowing SourceFileSyntax, audit: consuming Bool) {
        positions = SourceLocationConverter(fileName: copy file, tree: copy tree)
        self.file = consume file
        self.audit = audit
        super.init(viewMode: .sourceAccurate)
    }

    private func line(_ node: borrowing some SyntaxProtocol) -> Int {
        positions.location(for: node.positionAfterSkippingLeadingTrivia).line
    }

    private func report(_ number: borrowing Int, _ rule: borrowing String) {
        print("\(file):\(number): \(rule)")
    }

    override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind {
        for item in node.elements.dropFirst() {
            report(line(item), "enum-case — declare each case with its own case keyword")
        }
        return .visitChildren
    }

    private func checkBody(_ body: borrowing CodeBlockSyntax, rule: borrowing String) {
        if let first = body.statements.first, line(first) == line(body.leftBrace) {
            report(line(first), "\(rule) — start the body on a new line")
        }
    }

    override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
        checkBody(node.body, rule: "guard-body")
        return .visitChildren
    }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        checkBody(node.body, rule: "if-body")
        if let alternative = node.elseBody?.as(CodeBlockSyntax.self) {
            checkBody(alternative, rule: "if-body")
        }
        return .visitChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        checkBody(node.body, rule: "loop-body")
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        checkBody(node.body, rule: "loop-body")
        return .visitChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        checkBody(node.body, rule: "loop-body")
        return .visitChildren
    }

    private func checkList(
        _ items: consuming some SyntaxCollection,
        from opening: borrowing TokenSyntax,
        to closing: borrowing TokenSyntax,
        rule: borrowing String
    ) {
        // Check only lists that wrap across lines.
        guard items.count > 1, line(opening) != line(closing) else {
            return
        }

        // Compare adjacent boundaries so a nested call can span multiple lines.
        var previous = line(opening)
        for item in items {
            if line(item) == previous {
                report(previous, "\(rule) — put each item on its own line")
            }
            previous = positions.location(for: item.endPositionBeforeTrailingTrivia).line
        }

        // Keep the closing delimiter separate from the last item.
        if previous == line(closing) {
            report(previous, "\(rule) — move the closing parenthesis to its own line")
        }
    }

    override func visit(_ node: FunctionParameterClauseSyntax) -> SyntaxVisitorContinueKind {
        // Apply the same layout to every parameter list.
        checkList(node.parameters, from: node.leftParen, to: node.rightParen, rule: "parameters")

        // Audit ownership only where Swift permits explicit conventions.
        if audit, node.parent?.is(SubscriptDeclSyntax.self) != true {
            for parameter in node.parameters {
                let convention = parameter.type.firstToken(viewMode: .sourceAccurate)?.text
                if convention != "borrowing", convention != "consuming", convention != "inout" {
                    let name = parameter.secondName ?? parameter.firstName
                    report(line(parameter), "ownership — review the convention for \(name.text)")
                }
            }
        }
        return .visitChildren
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        // Limit body length checks to functions, initializers and explicit accessors.
        guard audit, let parent = node.parent,
              parent.is(FunctionDeclSyntax.self) || parent.is(InitializerDeclSyntax.self)
                || parent.is(AccessorDeclSyntax.self) else {
            return .visitChildren
        }

        // Count each line with a source token once, excluding the outer braces and trivia.
        let lines = Set(node.statements.tokens(viewMode: .sourceAccurate).map { line($0) })
        if lines.count > 50 {
            report(line(parent), "body-length — review \(lines.count) code lines")
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let opening = node.leftParen, let closing = node.rightParen {
            checkList(node.arguments, from: opening, to: closing, rule: "arguments")
        }
        return .visitChildren
    }

    private func isPlainCaseName(_ item: borrowing SwitchCaseItemSyntax) -> Bool {
        guard item.whereClause == nil,
            let pattern = item.pattern.as(ExpressionPatternSyntax.self),
            let member = pattern.expression.as(MemberAccessExprSyntax.self)
        else {
            return false
        }
        return member.base == nil && member.declName.argumentNames == nil
    }

    private func checkPatterns(_ label: borrowing SwitchCaseLabelSyntax) {
        // A short list of plain case names can share a line.
        let items = label.caseItems
        if items.count <= 3,
            line(label.caseKeyword) == line(label.colon),
            items.allSatisfy(isPlainCaseName)
        {
            return
        }

        // Keep each pattern separate when the list wraps or contains more complex patterns.
        var previous = 0
        for item in items {
            let current = line(item)
            if current == previous {
                report(current, "switch-pattern — put each pattern on a separate line")
            }
            previous = positions.location(for: item.endPositionBeforeTrailingTrivia).line
        }
    }

    override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
        // Check the patterns of an explicit case.
        if let label = node.label.as(SwitchCaseLabelSyntax.self) {
            checkPatterns(label)
        }

        // Check where the body starts for both case and default labels.
        if let first = node.statements.first,
            let colon = node.label.lastToken(viewMode: .sourceAccurate),
            line(first) == line(colon)
        {
            report(line(first), "switch-body — start the case body on a new line")
        }
        return .visitChildren
    }
}

// Read the optional audit flag before the file paths.
let arguments = CommandLine.arguments.dropFirst()
let audit = arguments.first == "--audit"

// Check each source file independently.
for file in arguments.dropFirst(audit ? 1 : 0) {
    // Measure the original lines, including comments.
    let source = try String(contentsOfFile: file, encoding: .utf8)
    for (index, line) in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
        if line.count > 120 {
            print("\(file):\(index + 1): line-width — keep lines within 120 columns")
        }
    }

    // Only syntax nodes can distinguish declarations from examples in comments and literals.
    let tree = Parser.parse(source: source)
    Layout(file: file, tree: tree, audit: audit).walk(tree)
}
