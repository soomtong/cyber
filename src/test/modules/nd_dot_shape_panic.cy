use nd
print(nd.zeros(2).dot(nd.zeros(3)))

--cytest: panic
--panic: `dot` needs vectors of the same length, not 2 and 3.
--
--[trace]
--nd:998:9 Nd.dot:
--        panic('`dot` needs vectors of the same length, not %{self.dims[0]} and %{o.dims[0]}.')
--        ^
--@MainPath():2:7 main:
--print(nd.zeros(2).dot(nd.zeros(3)))
--      ^
