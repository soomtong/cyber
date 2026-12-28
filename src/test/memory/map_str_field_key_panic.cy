-- A struct key that holds a `str` (`P{a str}`) is lent like a `str` (N-226).
type P:
    a str

fn main():
    m := Map[P, [][]str]{}
    m[P{a: 'x'}] = {{'a%{1}'.repeat(30)}, {'b'}}
    key := P{a: 'x'}
    t := &m[key][0][0]
    v := m[P{a: 'x'}]
    v[0] = {'zz%{1}'}
    print(t.*)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `m[key][0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 main:
--    v[0] = {'zz%{1}'}
--    ^
--@MainPath(): main
