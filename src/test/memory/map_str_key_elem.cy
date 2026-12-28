-- A borrow into the elements of a list in a map with a `str` local as key is marked, as with an `int` key. After the
-- last use of the borrow, a write through a copy of the entry is allowed (N-226).
fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    key := 'a'
    t := &m[key][0][0]
    print(t.*)
    v := m['a']
    v[1] = {'yy'}
    print(v[1][0])

--cytest: pass
