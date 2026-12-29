use nd
print(nd.stack_rows({nd.zeros(2), nd.zeros(3)}))

--cytest: panic
--panic: Vector 1 has 3 numbers, vector 0 has 2.
--
--[trace]
--nd:264:13 stack_rows:
--            panic('Vector %{i} has %{v.len()} numbers, vector 0 has %{cols}.')
--            ^
--@MainPath():2:7 main:
--print(nd.stack_rows({nd.zeros(2), nd.zeros(3)}))
--      ^
