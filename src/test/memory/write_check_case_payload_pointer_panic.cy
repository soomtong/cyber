-- The check of a write reads the path before the program does. Below the payload of a choice the path reads a pointer
-- (`q ^Q`), so the check keeps the check of the case: for another case it would follow the bytes of `C.n(4096)` (N-174).
type Q:
    rows [][]int
    k int

type W:
    q ^Q
    s str

type C enum:
    case n int
    case w W

type H:
    c C

global g ^H = ^H{c: C.n(4096)}

fn f():
    g.c.!w.q.rows[0] = {}

f()

--cytest: panic
--panic: Expected a value with the choice tag `1`, found `0`.
--
--[trace]
--@MainPath():21:5 f:
--    g.c.!w.q.rows[0] = {}
--    ^
--@MainPath():23:1 main:
--f()
--^
