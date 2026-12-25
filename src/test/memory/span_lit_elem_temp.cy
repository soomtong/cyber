use t 'test'

-- An element with a hidden temporary (`'a' + str(1)`) in a `[&]T{...}` literal kept in a local.
fn mk(i int) -> !str:
    if i < 0: return error.Neg
    return 'x' + str(i)

fn join(i int) -> !str:
    y := [&]str{'a' + str(1), mk(i)!, 'c'}
    return y[0] + y[1] + y[2]

fn try_join(i int) -> str:
    s := join(i) !else |e|:
        return str(e)
    return s

y := [&]str{'a' + str(1)}
t.eq(y[0], 'a1')

z := [&const]str{str(7) + 'q', 'w' + str(8)}
t.eq(z[1], 'w8')

t.eq(join(3)!, 'a1x3c')
t.eq(try_join(-1), 'error.Neg')

acc := ''
for 0..2 |k|:
    w := [&]str{str(k) + '!', str(k + 1) + '?'}
    acc += w[0] + w[1]
t.eq(acc, '0!1?1!2?')

-- Elements are evaluated in order, also when a later one adds a statement (`mk(i)!`).
fn say(calls &&str, s str) -> str:
    calls.* += s
    return s
fn order(i int) -> !str:
    calls := ''
    y := [&]str{say(&&calls, 'a'), mk(i)!, say(&&calls, 'c') + calls}
    return y[0] + y[1] + y[2]
t.eq(order(5)!, 'ax5cac')

-- An option of a span keeps the vector too.
fn first_opt() -> int:
    var o ?[&]int = {11, 22}
    return o.?[1]
t.eq(first_opt(), 22)

type H:
    c [&]int

-- `_` ends with the statement, so it can hold a borrow of a temporary.
_ = H{c: {1, 2}}

--cytest: pass
