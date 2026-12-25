use test

-- An exclusive borrow of a span itself changes which elements it covers, not the elements. Only an element reached
-- through the span is behind its shared borrow.
fn clear(s &&[&]int):
    s.* = {}

xs := []int{1, 2, 3}
sp := xs.span()
clear(&&sp)
test.eq(0, sp.len())
test.eq(3, xs.len())

type Reader:
    buf [&]byte

fn clear_bytes(b &&[&]byte):
    b.* = {}

bytes := []byte{1, 2, 3}
r := Reader{buf: bytes.span()}
clear_bytes(&&r.buf)
test.eq(0, r.buf.len())

-- Through an exclusive borrow of the record.
fn reset(rd &&Reader):
    clear_bytes(&&rd.buf)

r2 := Reader{buf: bytes.span()}
reset(&&r2)
test.eq(0, r2.buf.len())
test.eq(3, bytes.len())

--cytest: pass
