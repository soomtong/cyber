-- The span that the default of `?else` gives has no list of a branch that the statement can mark, so a local cannot
-- keep a borrow of its element. Keeping the span itself in a local first is checked through it (N-328, N-329).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    ys := [][]It{{mk(5)}}
    o := ?[&]It(none)
    sp := o ?else ys[0].span()
    w := &sp[0].ns[0]
    print(w.*)
    v := &(o ?else ys[0].span())[0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `(o ?else ys[0].span())[0].ns[0]` borrows into the elements of a list that a branch expression gives, so the borrow cannot be checked while a local keeps it. Keep the value of the branch expression in a local first.
--
--@MainPath():13:10:
--    v := &(o ?else ys[0].span())[0].ns[0]
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
