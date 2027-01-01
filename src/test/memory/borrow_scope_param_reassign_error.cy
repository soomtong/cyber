-- A `scope` function that assigns its parameter (`t = &t.kids[0]`) returns a borrow that is no longer a place of the
-- argument itself, so it is judged by the type of the parameter, and a local cannot keep the result (N-325).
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
--CompileError: `dig(&r)` can borrow into a list inside an element of a list or a vector that `dig` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():11:10:
--    v := dig(&r)
--         ^~~~~~~
--
