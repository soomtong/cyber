use test

type H:
    xs []int

global g ^H = ^H{xs: {1, 2}}

fn plus(xs &[]int) -> []int:
    out := xs.*
    out.append(9)
    return out

fn fail(xs &[]int) -> !int:
    if xs.len() > 0: return error.Boom
    return 1

fn first(xs &[]int) -> ?int:
    for xs.* |x|:
        return x
    return none

fn (&H) total() -> int:
    t := 0
    for self.xs |x|:
        t += x
    return t

-- The mark of a call ends when the call returns.
g.xs = plus(&g.xs)
h := g
h.xs = plus(&h.xs)
test.eq({1, 2, 9, 9}, g.xs)
g.xs = {h.total()}
test.eq({21}, g.xs)

-- It ends on an error, and on a return from inside a loop.
r := fail(&g.xs) !else 0
g.xs = {5}
test.eq(5, first(&g.xs).?)
g.xs = {6}

-- A loop's mark ends with the loop, also on a break.
for g.xs |x|:
    break
g.xs = {7}
for h.xs |x|:
    test.eq(7, x)
h.xs = {8}

-- Other fields of the same object are not borrowed.
type P:
    a []int
    b []int
global p ^P = ^P{a: {1}, b: {2}}
fn change_b():
    p.b = {3}
q := p
for q.a |x|:
    change_b()
test.eq({3}, p.b)

-- Inside a function too: the marks end with each call.
fn die(xs &[]int) -> never:
    panic('no')

fn work() -> int:
    g.xs = {g.*.total()}
    g.xs = plus(&g.xs)
    r2 := fail(&g.xs) !else 0
    g.xs = {r2}
    return if (g.xs.len() > 0) g.xs[0] else die(&g.xs)
test.eq(0, work())

--cytest: pass
