use nd
v := nd.zeros(2)
print(v[-1])

--cytest: panic
--panic: The index -1 is out of bounds for 2 elements.
--
--[trace]
--nd:197:9 Nd.at:
--        panic('The index %{i} is out of bounds for %{self.dims[0]} elements.')
--        ^
--nd:211:22 Nd.@index:
--    return self.data[self.at(i)]
--                     ^
--@MainPath():3:7 main:
--print(v[-1])
--      ^
