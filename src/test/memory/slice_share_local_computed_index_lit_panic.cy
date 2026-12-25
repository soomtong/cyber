-- The same through a literal with another operand, a call and a multiple declaration (N-222).
type It:
    s str

type W:
    p &It
    n int

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn pickf(scope a &It, n int) -> scope &It:
    return a

fn put(a &&It):
    a.* = mk('new')

fn main():
    xs := [][]It{{mk('a'), mk('b')}, {mk('c')}}
    ys := xs
    k := 0
    w := W{p: &ys[k + 1][0], n: k + 1}
    q := pickf(&ys[k + 0][0], k + 1)
    o, n := &ys[k + 0][1], 2
    put(&&xs[1][0])
    print(w.p.s)
    print(q.s)
    print(o.s)

--cytest: panic
--panic: Cannot change `xs[1][0]` while a local borrows `ys[k + 1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():25:9 main:
--    put(&&xs[1][0])
--        ^
--@MainPath(): main
