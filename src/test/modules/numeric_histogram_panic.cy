use numeric
print(numeric.zeros(0).histogram(3).counts)

--cytest: panic
--panic: A histogram needs at least one number.
--
--[trace]
--numeric:1436:9 NdArray.histogram:
--        panic('A histogram needs at least one number.')
--        ^
--@MainPath():2:7 main:
--print(numeric.zeros(0).histogram(3).counts)
--      ^
