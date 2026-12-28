-- A branch that borrows a map entry with a `str` key after checking it is not read again (N-226, N-220).
fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(3)}, {'b'}}
    d := [][]str{{'d%{1}'}}
    key := 'zz'
    t := if (m.contains(key)) &m[key][0][0] else &d[0][0]
    print(t.*)
    key = 'a'
    u := if (m.contains(key)) &m[key][0][0] else &d[0][0]
    print(u.*)

--cytest: pass
