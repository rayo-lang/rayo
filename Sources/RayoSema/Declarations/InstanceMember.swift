import RayoCheckedModule

/// What a name finds among the members of a value of a type.
enum InstanceMember {
    /// A struct's field, a place property: it names a part of the place that holds the struct. It is the field at
    /// `index` in the struct's declaration.
    case field(index: Int, Field)
    /// An array's count, a value property: a UInt that the array's type fixes, which names no place.
    case count(UInt64)
    /// A pointer's `pointee`, a place property: the place the pointer points to, which holds a value of the type.
    case pointee(RayoType)
    /// The methods that the type is declared with, among which a call through a value chooses.
    case methods([Signature])
    /// A method of a pointer to a value of the type, which a call through the pointer reaches.
    case pointerMethod(PointerMethod, pointee: RayoType)
    /// A member whose declaration failed, which was reported there. It might have been the one the use means, so
    /// the use reports nothing more.
    case failed
}
