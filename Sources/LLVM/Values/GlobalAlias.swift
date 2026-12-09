internal import CLLVM

/// A second name of a function, which code inside and outside the module may call it by.
public struct GlobalAlias: GlobalValue, Equatable {
    private let ref: LLVMValueRef

    init(_ ref: LLVMValueRef) {
        self.ref = ref
    }

    public var anyValue: AnyValue { AnyValue(ref) }

    /// The function the alias names.
    public var aliasee: Function { Function(LLVMAliasGetAliasee(ref)) }
}
