-- The receiver `xs[i]` is passed by value and is read before the struct literal argument adds its statement, so the
-- receiver panics first.
fn t(xs []int, ys []int, i int, j int):
    print(xs[i].fmt(.dec, {pad: ' ', width: ys[j]}))
t({1, 0, 2}, {0, 1, 2}, 8, 9)

--cytest: panic
--panic: The index 8 is out of bounds.
--
--[trace]
--core:217:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:1725:9 Slice.@index_addr:
--        panic_oob(idx)
--        ^
--@MainPath():4:11 t:
--    print(xs[i].fmt(.dec, {pad: ' ', width: ys[j]}))
--          ^
--@MainPath():5:1 main:
--t({1, 0, 2}, {0, 1, 2}, 8, 9)
--^
