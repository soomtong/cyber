use t 'test'

-- The mark of the header of a buffer that a local span of managed elements holds (N-369) does not stop:
-- - a release or a growth of the list after the last use of the span
-- - a read of the elements through the span or the list
-- - a release of a buffer that another value still shares
fn show(o &[][]str, p &&[]str) -> str:
    s := o.*[1].span()
    r := s[0] + s[1] + o.*[1][0]
    p.* = {}
    return r

fn grow(o &[][]str, p &&[]str) -> int:
    s := o.*[1].span()
    n := s.len()
    for 0..20 |i|:
        p.append('x')
    return n + p.len()

fn insert(o &[][]str, p &&[]str) -> str:
    s := o.*[1].span()
    p.insert(0, 'z')
    return s[0] + s[1]

fn shared(o &[][]str, p &&[]str) -> str:
    s := o.*[1].span()
    p.* = {}
    return s[0]

xs := [][]str{{'1', '5'}, {'2', '6'}}
ys := xs
t.eq(show(&ys, &&xs[1]), '262')
zs := [][]str{{'1', '5'}, {'2', '6'}}
ws := zs
t.eq(grow(&ws, &&zs[1]), 24)
is := [][]str{{'1', '5'}, {'2', '6'}}
js := is
t.eq(insert(&js, &&is[1]), 'z2')
vs := [][]str{{'1', '5'}, {'2', '6'}}
us := vs
keep := vs[1]
t.eq(shared(&us, &&vs[1]), '2')
t.eq(keep.len(), 2)

--cytest: pass
