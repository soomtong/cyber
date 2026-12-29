-- The target of a type alias makes and reads types as usual (N-278). A recursive type is written with the target
-- type in the field, not the alias (N-279).
use test

type Node[K Any]:
    v    K
    next ?^Node[K]
type L[K Any] = ?^Node[K]

-- A call in the target of an alias sees the types it uses resolved.
type Box[T Any]:
    a T
    b str
fn b2i(b bool) -> int:
    if b:
        return 3
    return 5
fn size(%T type) -> int:
    -- The body makes a new type.
    var o ?Box[T] = none
    return 3
type S1[K Any] = [type.size(Box[K])]K
type S2[K Any] = [type.size(?Box[K]) + type.size([3]K)]K
type S3[K Any] = [b2i(type.managed(Box[K]))]K
type S4[K Any] = [type.struct_state_len(Box[K])]K
type S5[K Any] = [size(K)]K
type U = [type.size(Box[i16])]int

-- The types that the target of an alias makes are resolved for a read at declaration time.
type V1 = Box[i16]
const N1 = type.size(V1)
type V2 = [2]Box[i32]
const M2 = type.managed(V2)
type W[K Any] = Box[K]
type V3 = ?W[i16]
const N3 = type.size(V3)
type Holder:
    arr [type.size(V4)]byte
type V4 = ?Box[i32]

-- A constant that the target reads resolves the types of its own declaration.
type V5 = [K5.a]int
const K5 Box[int] = Box[int]{a: 2, b: 'x'}

fn count(l L[int]) -> int:
    if l == none:
        return 0
    return 1 + count(l.?.next)

fn main():
    var x L[int] = ^Node[int]{v: 1, next: ^Node[int]{v: 2, next: none}}
    test.eq(2, x.?.next.?.v)
    test.eq(2, count(x))
    test.eq(type.size(Box[i8]), type.size(S1[i8]))
    test.eq(2 * (type.size(?Box[i16]) + 6), type.size(S2[i16]))
    test.eq(3, type.size(S3[i8]))
    test.eq(4, type.size(S4[i8]))
    test.eq(3, type.size(S5[i8]))
    test.eq(8 * type.size(Box[i16]), type.size(U))
    test.eq(type.size(Box[i16]), N1)
    test.eq(true, M2)
    test.eq(type.size(?Box[i16]), N3)
    test.eq(type.size(?Box[i32]), type.size(Holder))
    test.eq(16, type.size(V5))

--cytest: pass
