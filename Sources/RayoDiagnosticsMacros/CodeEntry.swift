import SwiftDiagnostics
import SwiftSyntax

/// One case of a `@Diagnostics` enum, as its `@Code` describes it.
struct CodeEntry {
    var name: String
    /// The labels of the case's values, in order.
    var valueLabels: [String]
    var number: Int
    /// `error` or `warning`, as the `@Code` names the code's severity.
    var severity: String
    var message: MessageTemplate
    var numberNode: ExprSyntax

    /// Reads `caseDecl`'s entry, or reports what keeps it from having one and returns nil.
    static func read(_ caseDecl: EnumCaseDeclSyntax, reporting errors: inout [Diagnostic]) -> CodeEntry? {
        // Find the one case, its one `@Code`, and that code's arguments.
        guard let element = onlyElement(of: caseDecl, reporting: &errors),
              let code = onlyCode(on: caseDecl, named: element.name.text, reporting: &errors),
              let arguments = CodeArguments(code) else {
            return nil
        }

        // Read every part before any of them fails the entry, so that each wrong one is reported.
        let values = labeledValues(of: element, reporting: &errors)
        let number = number(in: arguments.number, reporting: &errors)
        let message = message(in: arguments.message, reporting: &errors)
        guard let values, let number, let message else {
            return nil
        }

        // The message has to name each value, and nothing else.
        let messageMatches = placeholdersMatch(
            message,
            writtenAt: arguments.message,
            values: values,
            reporting: &errors,
        )
        guard messageMatches else {
            return nil
        }

        // Put the parts together.
        return CodeEntry(
            name: element.name.text,
            valueLabels: values.map(\.label),
            number: number,
            severity: arguments.severity,
            message: message,
            numberNode: arguments.number,
        )
    }

    /// The pattern that matches the case and binds its values in order, as `v0`, `v1` and so on.
    var bindingPattern: String {
        // A case without values has none to bind.
        guard !valueLabels.isEmpty else {
            return ".\(name)"
        }

        // Bind each value by its position.
        let values = valueLabels.indices.map { "let v\($0)" }
        return ".\(name)(\(values.joined(separator: ", ")))"
    }

    /// The message as a Swift string literal that interpolates the values `bindingPattern` binds.
    var messageLiteral: String {
        "\"\(message.literalContent(valuesLabeled: valueLabels))\""
    }

    // MARK: Steps of reading an entry

    /// The one case `caseDecl` declares, reporting a declaration of several.
    private static func onlyElement(
        of caseDecl: EnumCaseDeclSyntax,
        reporting errors: inout [Diagnostic],
    ) -> EnumCaseElementSyntax? {
        guard caseDecl.elements.count == 1 else {
            errors.append(Diagnostic(node: caseDecl.caseKeyword, message: CodeTableError.oneCasePerCode))
            return nil
        }
        return caseDecl.elements.first
    }

    /// The `@Code` on `caseDecl`, which declares the case `name`, reporting none, and any after the first.
    private static func onlyCode(
        on caseDecl: EnumCaseDeclSyntax,
        named name: String,
        reporting errors: inout [Diagnostic],
    ) -> AttributeSyntax? {
        // Report a case without a code.
        let codes = caseDecl.attributes.compactMap { $0.as(AttributeSyntax.self) }.filter(isCode)
        guard let code = codes.first else {
            errors.append(Diagnostic(node: caseDecl.caseKeyword, message: CodeTableError.caseWithoutCode(name)))
            return nil
        }

        // The case keeps its first code, and each one after it is reported.
        errors += codes.dropFirst().map { Diagnostic(node: $0, message: CodeTableError.oneCodePerCase) }
        return code
    }

    /// `element`'s values with their labels, or nil after reporting each value without one.
    private static func labeledValues(
        of element: EnumCaseElementSyntax,
        reporting errors: inout [Diagnostic],
    ) -> [LabeledValue]? {
        // Report every value without a label.
        let parameters = element.parameterClause?.parameters.map { $0 } ?? []
        let unlabeled = parameters.filter { LabeledValue($0) == nil }
        errors += unlabeled.map { Diagnostic(node: $0, message: CodeTableError.unlabeledValue(element.name.text)) }

        // Give the values only where each has one.
        return unlabeled.isEmpty ? parameters.compactMap(LabeledValue.init) : nil
    }

    /// The positive integer `expression` writes, reporting anything else.
    private static func number(in expression: ExprSyntax, reporting errors: inout [Diagnostic]) -> Int? {
        if let value = expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, value > 0 {
            return value
        }
        errors.append(Diagnostic(node: expression, message: CodeTableError.numberNotLiteral))
        return nil
    }

    /// The message `expression` writes, reporting one that isn't a plain string literal.
    private static func message(in expression: ExprSyntax, reporting errors: inout [Diagnostic]) -> MessageTemplate? {
        if let message = MessageTemplate(expression) {
            return message
        }
        errors.append(Diagnostic(node: expression, message: CodeTableError.messageNotPlain))
        return nil
    }

    /// Whether `message` names each of `values` and nothing else, reporting a placeholder that names no
    /// value, and a value no placeholder names. A macro's error is placed at the start of a syntax node,
    /// so a placeholder's error is at the whole message, `expression`.
    private static func placeholdersMatch(
        _ message: MessageTemplate,
        writtenAt expression: ExprSyntax,
        values: [LabeledValue],
        reporting errors: inout [Diagnostic],
    ) -> Bool {
        // Compare the names on both sides.
        let named = message.placeholderLabels
        let unknown = named.filter { label in !values.contains { $0.label == label } }
        let unused = values.filter { !named.contains($0.label) }

        // Report each name that only one side has.
        errors += unknown.map { Diagnostic(node: expression, message: CodeTableError.unknownPlaceholder($0)) }
        errors += unused.map { Diagnostic(node: $0.parameter, message: CodeTableError.unusedValue($0.label)) }
        return unknown.isEmpty && unused.isEmpty
    }

    /// Whether `attribute` is `@Code`, written alone or after its module's name.
    private static func isCode(_ attribute: AttributeSyntax) -> Bool {
        if let name = attribute.attributeName.as(IdentifierTypeSyntax.self) {
            return name.name.text == "Code"
        }
        return attribute.attributeName.as(MemberTypeSyntax.self)?.name.text == "Code"
    }
}

/// A value of a case, and the label a message names it by.
private struct LabeledValue {
    var label: String
    var parameter: EnumCaseParameterSyntax

    /// Nil when `parameter` has no label, or `_`.
    init?(_ parameter: EnumCaseParameterSyntax) {
        guard let label = parameter.firstName, label.tokenKind != .wildcard else {
            return nil
        }
        self.label = label.identifier?.name ?? label.text
        self.parameter = parameter
    }
}

/// The arguments of a `@Code`: its number, and its message under the label that names its severity.
private struct CodeArguments {
    var number: ExprSyntax
    var severity: String
    var message: ExprSyntax

    /// Nil when the arguments don't fit `@Code`, which the compiler reports.
    init?(_ code: AttributeSyntax) {
        // A `@Code` has a number and a message.
        guard case .argumentList(let list) = code.arguments, list.count == 2 else {
            return nil
        }
        let arguments = Array(list)

        // The message's label names the severity.
        guard let severity = arguments[1].label?.text, severity == "error" || severity == "warning" else {
            return nil
        }

        // Keep each argument's expression.
        number = arguments[0].expression
        self.severity = severity
        message = arguments[1].expression
    }
}
