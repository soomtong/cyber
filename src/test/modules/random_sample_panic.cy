use random
print(random.sample([]int{1, 2}, 3))

--cytest: panic
--panic: Cannot take 3 of 2 elements.
--
--[trace]
--random:110:9 sample[int]:
--        panic('Cannot take %{k} of %{xs.len()} elements.')
--        ^
--@MainPath():2:7 main:
--print(random.sample([]int{1, 2}, 3))
--      ^
