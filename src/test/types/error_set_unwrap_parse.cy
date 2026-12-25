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

-- `!%` in an expression is the remainder of the unwrapped value, also after a name, a field or a group.
n := 2
test.eq(r!%n, 1)
type S:
    r !int
s := S{r: 5}
test.eq(s.r!%n, 1)
test.eq((h())!%n, 1)
odd := false
if r!%n == 1:
    odd = true
test.eq(odd, true)

-- In a signature, `E!%T` infers the payload type.
fn un(res A!%T) -> T:
    return res !else panic('failed')

fn ok() -> A!int:
    return 3

test.eq(un(ok()), 3)

type B error:
    case Z

fn un_opt(res ?A!%T) -> T:
    r := res.?
    return r !else panic('failed')

var oa ?A!int = ok()
test.eq(un_opt(oa), 3)

fn un_union(res (A || B)!%T) -> T:
    return res !else panic('failed')

test.eq(un_union(ok()), 3)

-- `E![N]T` and the other payload types.
fn pair() -> A![2]int:
    return [2]int{1, 2}

test.eq(pair()![1], 2)
test.eq(type.name(A![2]int), 'A![2]int')
test.eq(type.name(A![]int), 'A![]int')
test.eq(type.name(A!?int), 'A!?int')
test.eq(type.name(A!void), 'A!void')

--cytest: pass
