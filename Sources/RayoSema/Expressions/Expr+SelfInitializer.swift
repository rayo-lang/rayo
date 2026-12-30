import RayoSyntax

extension Expr {
    /// Whether the expression is `self.init`, by which a call in an initializer reaches the struct's others.
    var namesInitializerOfSelf: Bool {
        guard case .name(.explicit(let base), let member) = kind else {
            return false
        }
        return member.text == Keyword.`init`.rawValue
            && base.unparenthesized.unqualifiedName?.text == Keyword.`self`.rawValue
    }
}
