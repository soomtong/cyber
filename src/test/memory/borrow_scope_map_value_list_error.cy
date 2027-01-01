-- A `scope` call that lends an element of a list in a map value of its argument (`&self.m['a'][0][1]`) cannot be
-- marked, because the call does not know the entries, an error (N-240).
global gr [][]int = {}
type T:
    m Map[str, [][]int]
fn (scope &T) fst() -> scope &int:
    return &self.m['a'][0][1]
fn f(rs [][]int):
    var m Map[str, [][]int] = {}
    m['a'] = rs
    t := T{m: m}
    r := t.fst()
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)

--cytest: error
--CompileError: `t.fst()` can borrow into a list inside an element of a list or a vector that `fst` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():12:10:
--    r := t.fst()
--         ^~~~~~~
--
