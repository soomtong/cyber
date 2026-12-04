use t 'test'

-- The empty slice at the end of a `[N]T`. Before, `v[N..N]` took the address of `v[N]` and panicked.
v := [4]int{1, 2, 3, 4}
t.eq(0, v[4..4].len())
t.eq(0, v[4..].len())
t.eq(2, v[2..4].len())
var e [0]int = {}
t.eq(0, e[0..0].len())

-- An empty slice to a native function. Before, its null pointer stopped the host.
var none_ []byte = {}
t.eq(Wyhash.hash(0, ''.span()), Wyhash.hash(0, none_.span()))
t.eq(true, str.is_utf8(none_.span()))

-- Other empty `[N]T` results. Before, they took the address of the element 0 and panicked.
t.eq(0, (e ** 3).len())
t.eq(0, ([2]int{1, 2} ** 0).len())
t.eq(2, ([2]int{1, 2} + e).len())
t.eq(0, e.as_ptr_span().length)

-- `update` in pieces gives the hash of the whole input, also when a piece fills the buffer of 48 bytes. Before, a
-- piece that filled it exactly panicked (`v[N..N]` above).
for {0, 1, 15, 16, 17, 47, 48, 49, 95, 96, 97, 200} |n|:
    var data []byte = {}
    for 0..n |i|:
        data += byte((i * 31 + 7) % 251)
    whole := Wyhash.hash(0, data.span())
    for {1, 3, 16, 47, 48, 64} |piece|:
        h := Wyhash(0)
        i := 0
        while i < n:
            end := if (i + piece < n) i + piece else n
            h.update(data[i..end])
            i = end
        t.eq(whole, h.final())

--cytest: pass
