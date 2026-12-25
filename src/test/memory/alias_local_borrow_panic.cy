-- `r` keeps a borrow of an element of `h.xs`. Changing `h.xs` through `h2`, the same object, would free it.
type H:
    xs []str

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
r := &h.xs[0]
h2.xs = {'zz'}
print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():8:1 main:
--h2.xs = {'zz'}
--^
