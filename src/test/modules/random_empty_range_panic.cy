use random
print(random.int(5..5))

--cytest: panic
--panic: Empty range: 5..5.
--
--[trace]
--random:40:9 check_range:
--        panic('Empty range: %{r.start}..%{r.end}.')
--        ^
--random:64:5 int:
--    check_range(r)
--    ^
--@MainPath():2:7 main:
--print(random.int(5..5))
--      ^
--