use t 'test'

-- The marks of plain buffers inside list elements are checked only when the buffer is released (N-239):
-- - a buffer that another value still holds stays alive, so releasing one holder is fine
-- - writes of plain elements under the mark are not checked
-- - an exclusive loop that replaces each inner list is fine
fn show(o &[][]int, p &&[]int) -> int:
    r := &o.*[1][0]
    p.* = {}
    return r.*

xs := [][]int{{1}, {2}}
keep := xs[1]
ys := xs
t.eq(show(&ys, &&xs[1]), 2)
t.eq(keep.len(), 1)

fn bump(o &&[][]int) -> int:
    r := &o.*[0][0]
    o.*[0][1] = 7
    return r.* + o.*[0][1]

zs := [][]int{{1, 2}}
t.eq(bump(&&zs), 8)

for zs |&&z|:
    z.* = {}
t.eq(zs[0].len(), 0)

--cytest: pass
