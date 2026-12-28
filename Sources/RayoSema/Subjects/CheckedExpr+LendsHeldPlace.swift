import RayoCheckedModule

extension CheckedExpr {
    /// Whether the value is a place that a local holds or a pointer leads to, on some path at least, which a branch or
    /// an `unsafe` block only lends. A part of a temporary, such as a field of a call's result, is no such place, since
    /// nothing else owns it.
    var lendsHeldPlace: Bool {
        switch kind {
        case .place(let place, .lend):
            if case .temporary(let holder) = place.root {
                holder.lendsHeldPlace
            } else {
                true
            }
        case .if(_, let then, let otherwise):
            then.value?.lendsHeldPlace == true || otherwise.value?.lendsHeldPlace == true
        case .match(let match):
            match.arms.contains { $0.body.value?.lendsHeldPlace == true }
        case .block(_, let value):
            value?.lendsHeldPlace == true
        default:
            false
        }
    }
}
