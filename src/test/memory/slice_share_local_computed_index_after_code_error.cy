-- A borrow at a computed index after an operand that runs code cannot be checked, so a local cannot keep it (N-222).
type It:
    s str
type W2:
    a &It
    b &It
fn mk(s str) -> It:
    return It{s: s.concat('!')}
fn elem(scope a &It) -> scope &It:
    return a
fn main():
    xs := [][]It{{mk('a')}, {mk('b')}}
    ys := xs
    k := 0
    v := W2{a: elem(&ys[0][0]), b: &ys[k + 1][0]}
    print(v.b.s)

--cytest: error
--CompileError: `ys[k + 1][0]` borrows into the elements of a list at a computed index after an operand that runs code, so the borrow cannot be checked while a local keeps it. Compute that operand or the index in a statement before this one.
--
--@MainPath():15:36:
--    v := W2{a: elem(&ys[0][0]), b: &ys[k + 1][0]}
--                                   ^~~~~~~~~~~~~
--
