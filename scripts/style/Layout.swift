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
        if previous == line(closing) {
            report(previous, "\(rule) — move the closing parenthesis to its own line")
        }
    }

    override func visit(_ node: FunctionParameterClauseSyntax) -> SyntaxVisitorContinueKind {
        checkList(node.parameters, from: node.leftParen, to: node.rightParen, rule: "parameters")
        // Swift permits ownership modifiers on function and initializer parameters, but rejects them on indices.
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

    override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
        if let label = node.label.as(SwitchCaseLabelSyntax.self) {
            var previous = 0
            for item in label.caseItems {
                if line(item) == previous {
                    report(previous, "switch-pattern — put each pattern on a separate line")
                }
                previous = line(item)
            }
        }

        if let first = node.statements.first,
            let colon = node.label.lastToken(viewMode: .sourceAccurate),
            line(first) == line(colon)
        {
            report(line(first), "switch-body — start the case body on a new line")
        }
        return .visitChildren
    }
}

let arguments = CommandLine.arguments.dropFirst()
let audit = arguments.first == "--audit"
for file in arguments.dropFirst(audit ? 1 : 0) {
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
