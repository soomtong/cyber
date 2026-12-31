-- The key of a map entry that a branch borrows would be looked up again for the mark, also when the branch did not run,
-- so a local cannot keep an element of that list (N-320).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    m := Map[str, []It]{}
    zs := []It{mk(7)}
    key := 'a'
    v := &(if (m.contains(key)) &m[key] else &zs)[0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `(if (m.contains(key)) &m[key] else &zs)[0].ns[0]` borrows into the elements of a list that a branch expression gives, so the borrow cannot be checked while a local keeps it. Keep the value of the branch expression in a local first.
--
--@MainPath():11:10:
--    v := &(if (m.contains(key)) &m[key] else &zs)[0].ns[0]
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
