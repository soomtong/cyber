-- A write into a slice that a map at a computed key holds finds the place after the key, the index and the value, as
-- before the check (N-56). The value can change the map.
fn key() -> str:
    print('key')
    return 'a'

fn val() -> []str:
    print('val')
    return {'z%{1}'}

fn grow(m &&Map[str, [][]str]) -> []str:
    for 0..200 |i|:
        m['k%{i}'] = {{'x%{i}'}}
    return {'new%{1}'}

fn main():
    m := Map[str, [][]str]{}
    m['a'] = {{'a%{1}'.repeat(30)}, {'b'}}
    m[key()][0] = val()
    print(m['a'][0][0])
    k := 'a'
    m[k][0] = grow(&&m)
    print(m['a'][0][0])

--cytest: pass
--key
--val
--z1
--new1
