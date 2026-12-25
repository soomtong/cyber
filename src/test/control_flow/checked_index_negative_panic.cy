-- `i < xs.len()` says nothing about a negative index, so the check of `xs[i]` stays.
fn last_below(xs &[]int, i_ int) -> int:
    i := i_
    while i < xs.len():
        i -= 1
        if i < xs.len() and xs[i] > 100:
            return i
    return -1

xs := []int{1, 2, 3}
print(last_below(&xs, 1))

--cytest: panic
--panic: The index -1 is out of bounds.
--
--[trace]
--core:217:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:1718:9 Slice.@index_addr:
--        panic_oob(idx)
--        ^
--@MainPath():6:29 last_below:
--        if i < xs.len() and xs[i] > 100:
--                            ^
--@MainPath():11:7 main:
--print(last_below(&xs, 1))
--      ^
