-- An element of a slice that a map holds at a computed key is checked against the marks too (N-56).
fn main():
    xs := [][]str{{'a%{1}'}, {'b'}}
    m := Map[str, [][]str]{}
    m['k1'] = xs
    key := 'k%{1}'
    r := &xs[0][0]
    m[key][0] = {'c'}
    print(r.*)

--cytest: panic
--panic: Cannot change `m[key][0]` while a local borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():8:5 main:
--    m[key][0] = {'c'}
--    ^
--@MainPath(): main
