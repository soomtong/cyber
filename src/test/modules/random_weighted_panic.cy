use random
print(random.weighted({1, -2}))

--cytest: panic
--panic: The weight -2.0 at the index 1 is negative or not finite.
--
--[trace]
--random:124:13 check_weights:
--            panic('The weight %{w} at the index %{i} is negative or not finite.')
--            ^
--random:105:14 weighted:
--    total := check_weights(weights)
--             ^
--@MainPath():2:7 main:
--print(random.weighted({1, -2}))
--      ^
