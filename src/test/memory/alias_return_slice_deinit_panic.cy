-- An element of a managed slice that a function returns a borrow of is marked while it releases its locals (N-170).
type H:
    with NoCopy
    rows [][]int
global gr [][]int = {}
type Z:
    n int
fn (&&Z) @deinit(): gr[0] = {}
fn pick(scope h ^H) -> scope &int:
    z := ^Z{n: 1}
    return &h.rows[0][1]
h := ^H{rows: {}}
h.rows.append({1, 2, 3})
gr = h.rows
print(pick(h).*)

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `h.rows[0][1]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():8:21 Z.@deinit:
--fn (&&Z) @deinit(): gr[0] = {}
--                    ^
--core:4655:9 @destruct[Z]:
--        val.@deinit()
--        ^
--core:4593:13 @deinitObject[Z]:
--            @destruct(T, as obj)
--            ^
--@MainPath():11:5 pick:
--    return &h.rows[0][1]
--    ^
--@MainPath():15:7 main:
--print(pick(h).*)
--      ^
