-- A `scope` function that assigns its parameter a borrow into the elements of a list that the parameter reaches
-- (`t = &t.kids[0]`) is an error: the mark would read the list through the new value (N-325, N-364).
type Tr:
    ns []int
    kids []Tr
fn dig(scope t &Tr) -> scope &Tr:
    t = &t.kids[0]
    return &t.kids[0]
fn main():
    r := Tr{ns: {1}, kids: {Tr{ns: {2}, kids: {Tr{ns: {3}, kids: {}}}}}}
    v := dig(&r)
    print(v.ns[0])

--cytest: error
--CompileError: `t` is set to a borrow into the elements of a list that it reaches itself, so the list cannot be checked after the statement. Keep the cursor as a reference (`^T`) or an index.
--
--@MainPath():7:9:
--    t = &t.kids[0]
--        ^~~~~~~~~~
--
