-- A `scope` call that borrows a list in a map with a `str` local as key marks its elements (N-226).
fn first(scope xs &[]str) -> scope &str:
    return &xs[0]

fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    key := 'a'
    t := first(&m[key][0])
    v := m['a']
    v[0] = {'zz%{1}'}
    print(t.*)

--cytest: panic
--panic: Cannot change `v[0]` while a local borrows `m[key][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 main:
--    v[0] = {'zz%{1}'}
--    ^
--@MainPath(): main
