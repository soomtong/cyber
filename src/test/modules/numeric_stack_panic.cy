use numeric
print(numeric.stack_rows({numeric.zeros(2), numeric.zeros(3)}))

--cytest: panic
--panic: Vector 1 has 3 numbers, vector 0 has 2.
--
--[trace]
--numeric:362:13 stack_rows:
--            panic('Vector %{i} has %{v.len()} numbers, vector 0 has %{cols}.')
--            ^
--@MainPath():2:7 main:
--print(numeric.stack_rows({numeric.zeros(2), numeric.zeros(3)}))
--      ^
