-- A value that a `scope` method returns with a borrow into a list in a map of the receiver (`&self.m['a'][0][1]`)
-- marks that borrow too (N-343 review).
global gr [][]int = {}

type W:
    a &float
    b &int

type T:
    m Map[str, [][]int]
    rows [][]float

fn (scope &T) fst() -> scope W:
    return W{a: &self.rows[0][0], b: &self.m['a'][0][1]}

fn f(rs [][]int):
    var m Map[str, [][]int] = {}
    m['a'] = rs
    t := T{m: m, rows: {{1.5}}}
    w := t.fst()
    gr[0] = {}
    junk := []int{99, 98}
    print(w.b.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `t.fst()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:2092:9 check_free:
--        @borrow_check(@unsafeCast(int, buf), 0, '\x02the elements of a list')
--        ^
--core:1820:9 Slice.@deinit:
--        check_free(@unsafeCast(Ptr[RawBuffer[byte]], self.buf))
--        ^
--core:5661:9 @destruct[[]int]:
--        val.@deinit()
--        ^
--core:1844:5 Slice.@set_index:
--    self.ptr[idx] = val
--    ^
--@MainPath():21:5 f:
--    gr[0] = {}
--    ^
--@MainPath():27:1 main:
--f(rs)
--^
