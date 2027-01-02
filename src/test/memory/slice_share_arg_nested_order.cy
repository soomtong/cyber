-- The checks of a call that is an argument of another call change no order: an earlier argument of the outer call that
-- returns a borrow runs first, and the inner call sees what it changed (N-218).
type It:
    s str

global n []int = {0}

fn grow(scope o &It) -> scope &It:
    n << 0
    return o

fn bump(scope o &It, k &&int) -> scope &It:
    k.* = 1
    return o

fn put(b &It, p &&[]It) -> int:
    p.* = {It{s: b.s.concat('!')}}
    return 1

fn turn(b &It, p &&[]It, k &&int) -> int:
    p.*[0].s = b.s
    k.* = 1 - k.*
    return 2

fn eat(o &It, r int):
    print('%{o.s} %{r}')

fn count() -> int:
    return n.len()

fn link(o &It, row &&[]It, c int, b &It):
    row.* << It{s: b.s}
    print('%{o.s} %{c} %{row.len()}')

type L:
    p &&It

fn join(o &It, c int, l L):
    l.p.s = o.s.concat('%{c}')

fn main():
    other := It{s: 'z'}
    zs := []It{It{s: 'x'}, It{s: 'y'}}

    lists := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
    eat(grow(&other), put(&zs[0], &&lists[n.len() - 1]))
    print('%{lists[0][0].s} %{lists[1][0].s}')

    k := 0
    eat(bump(&other, &&k), put(&zs[1], &&lists[k + 0]))
    print('%{lists[0][0].s} %{lists[1][0].s}')

    -- The index of the outer argument is read before the inner call changes `k`.
    idx := []int{0, 1}
    k = 0
    eat(&zs[idx[k]], turn(&zs[0], &&lists[0], &&k))

    -- The checks do not move `count()` before `grow(...)`. A borrow into a list there would need a mark, which the call
    -- cannot have (`slice_share_arg_late_mark_error.cy`).
    n = {0}
    row := []It{}
    other2 := It{s: 'x'}
    link(grow(&other), &&row, count(), &other2)
    join(grow(&other), count(), L{p: &&zs[0]})
    print(zs[0].s)

--cytest: pass
--z 1
--a x!
--z 1
--a y!
--x 2
--z 2 1
--z3
