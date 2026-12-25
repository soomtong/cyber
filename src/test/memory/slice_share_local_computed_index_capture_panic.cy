-- An `if` capture that borrows an element of an inner list at a computed index marks the inner list too (N-222).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn put(a &&It):
    a.* = mk('new')

fn main():
    xs := [][]It{{mk('a')}, {mk('b')}}
    ys := xs
    k := 0
    if (?&It(&ys[k + 1][0])) |r|:
        print(r.s)
        put(&&xs[1][0])
        print(r.s)

--cytest: panic
--panic: Cannot change `xs[1][0]` while a local borrows `ys[k + 1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:13 main:
--        put(&&xs[1][0])
--            ^
--@MainPath(): main
