-- A borrow into the elements of a list in a map with a `str` local as key (`&m[key][0][0]`) is marked, so a write
-- through a copy of the entry (`v[0] = ...`) panics. Changing the key afterwards does not end the mark (N-226).
fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    m['b'] = {{'q'}}
    key := 'a'
    t := &m[key][0][0]
    key = 'b'
    v := m['a']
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
