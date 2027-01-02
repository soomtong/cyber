-- A branch that borrows a list element in a map entry with a local `str` key marks the entry, so a write through a copy
-- of the list panics (N-242).
fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    d := [][]str{{'d%{1}'}}
    key := 'a'
    t := if (m.contains(key)) &m[key][0][0] else &d[0][0]
    v := m['a']
    v[0] = {'zz%{1}'}
    print(t.*)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `m[key][0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:5 main:
--    v[0] = {'zz%{1}'}
--    ^
--@MainPath(): main
