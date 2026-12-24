use random
print(random.int(5..5))

--cytest: panic
--panic: The range 5..5 is empty.
--
--[trace]
--random:42:9 check_range:
--        panic('The range %{r.start}..%{r.end} is empty.')
--        ^
--random:63:5 int:
--    check_range(r)
--    ^
--@MainPath():2:7 main:
--print(random.int(5..5))
--      ^
--