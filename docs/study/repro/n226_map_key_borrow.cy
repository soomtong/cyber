-- N-226: `t := &m[key][0][0]` with a `str` local key marks only `m`. Replacing `m[key][0]` through a copy should panic.
fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    key := 'a'
    t := &m[key][0][0]
    v := m['a']
    v[0] = {'zz%{1}'}
    print(t.*)
