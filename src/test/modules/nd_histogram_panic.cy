use nd
print(nd.zeros(0).histogram(3).counts)

--cytest: panic
--panic: A histogram needs at least one number.
--
--[trace]
--nd:1037:9 Nd.histogram:
--        panic('A histogram needs at least one number.')
--        ^
--@MainPath():2:7 main:
--print(nd.zeros(0).histogram(3).counts)
--      ^
