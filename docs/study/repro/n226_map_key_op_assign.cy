-- N-226: `+=` of a list element (`Slice.+=`) through a map with a `str` local key is not checked against the borrows of
-- the copies. Debug: "Retaining untracked heap object". A string literal key panics.
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    m := Map[str, [][]str]{}
    m['k1'] = xs
    key := 'k%{1}'
    r := &xs[0][0]
    m[key][0] += {'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n', 'o', 'p', 'q'}
    print(r.*)
