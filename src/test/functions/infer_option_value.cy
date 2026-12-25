use test

-- A value for a `?%T` parameter binds `T` from its own type and is wrapped, as for a `?int` parameter.
type Node[T Any]:
    value T
    next  ?^Node[T]

fn count(n ?^Node[%T]) -> int:
    node := n ?else return 0
    return 1 + count(node.next)

first := ^Node[str]{value: 'a', next: ^Node[str]{value: 'b', next: none}}
test.eq(count(first), 2)
test.eq(count(first.next), 1)

fn or_zero(x ?%T) -> T:
    return x ?else T(0)

test.eq(or_zero(5), 5)
test.eq(or_zero(2.5), 2.5)
var none_int ?int = none
test.eq(or_zero(none_int), 0)

--cytest: pass
