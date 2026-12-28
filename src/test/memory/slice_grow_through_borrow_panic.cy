-- An append through `&&[]T` that outgrows a buffer that the slice holds alone moves the elements to a new buffer and
-- frees the old one. It is checked against the borrows into the elements (N-221).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn grow(p &&[]It, o &[][]It):
    t := &o.*[1][0].s
    for 0..20 |i|:
        p.* << mk('x%{i}')
    print(t.*)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
grow(&&xs[1], &ys)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0].s`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:9 grow:
--        p.* << mk('x%{i}')
--        ^
--@MainPath():17:1 main:
--grow(&&xs[1], &ys)
--^
