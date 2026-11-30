use test

-- After a value, `!` unwraps: `E!T` is only read after the name of a type.
type A error:
    case X

fn h() -> !int:
    return 7

fn g() -> !?str:
    return 'ab'

fn list() -> ![]int:
    return []int{4, 5}

test.eq(h()!%2, 1)
test.eq(h()!**2, 49)
test.eq(g()!?else 'd', 'ab')
test.eq(g()!?.len(), 2)
r := h()
test.eq(r!%3, 1)
xs := list()
test.eq(xs![0], 4)
test.eq(list()![1], 5)

-- `E![N]T` and the other payload types.
fn pair() -> A![2]int:
    return [2]int{1, 2}

test.eq(pair()![1], 2)
test.eq(type.name(A![2]int), 'A![2]int')
test.eq(type.name(A![]int), 'A![]int')
test.eq(type.name(A!?int), 'A!?int')
test.eq(type.name(A!void), 'A!void')

--cytest: pass
