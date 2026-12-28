-- A loop over a list in a map with a `str` local as key marks its elements (N-226).
fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    key := 'a'
    for m[key][0] |&s|:
        v := m['a']
        v[0] = {'zz%{1}'}
        print(s.*)

--cytest: panic
--panic: Cannot change `v[0]` while a call or a loop up the stack borrows `m[key][0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():8:9 main:
--        v[0] = {'zz%{1}'}
--        ^
--@MainPath(): main
